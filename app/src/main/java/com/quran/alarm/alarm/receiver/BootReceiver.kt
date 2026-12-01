package com.quran.alarm.alarm.receiver

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import androidx.core.content.ContextCompat
import com.quran.alarm.alarm.data.repository.AlarmRepositoryImpl
import com.quran.alarm.alarm.data.scheduler.AlarmSchedulerImpl
import com.quran.alarm.alarm.data.storage.AlarmSessionStore
import com.quran.alarm.alarm.domain.model.AlarmItem
import com.quran.alarm.alarm.domain.repository.AlarmRepository
import com.quran.alarm.alarm.domain.scheduler.AlarmScheduler
import com.quran.alarm.alarm.service.AlarmAlertIntentFactory
import com.quran.alarm.alarm.service.AlarmForegroundService
import java.util.Calendar
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * BroadcastReceiver responsible for rescheduling all active alarms upon device reboot.
 *
 * Isolates accepted actions per receiver subclass, guards non-protected quickboot actions against
 * third-party spoofing/flooding, and executes rescheduling on a single serialized executor to prevent
 * concurrent race conditions or unbounded thread creation.
 */
open class BootReceiver : BroadcastReceiver() {

    companion object {
        const val ACTION_QUICKBOOT_POWERON = "android.intent.action.QUICKBOOT_POWERON"
        const val ACTION_HTC_QUICKBOOT_POWERON = "com.htc.intent.action.QUICKBOOT_POWERON"

        val BOOT_ACTIONS = setOf(
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_LOCKED_BOOT_COMPLETED,
            ACTION_QUICKBOOT_POWERON,
            ACTION_HTC_QUICKBOOT_POWERON
        )

        private val QUICKBOOT_ACTIONS = setOf(
            ACTION_QUICKBOOT_POWERON,
            ACTION_HTC_QUICKBOOT_POWERON
        )

        internal const val MAX_QUICKBOOT_UPTIME_MS = 5 * 60_000L

        private val SERIAL_EXECUTOR: Executor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "QuranAlarm-BootReschedule").apply { isDaemon = true }
        }

        private val quickBootHandledThisProcess = AtomicBoolean(false)

        internal fun resetQuickBootGuardForTesting() {
            quickBootHandledThisProcess.set(false)
        }
    }

    protected open val acceptedActions: Set<String>
        get() = BOOT_ACTIONS

    var repositoryProvider: (Context) -> AlarmRepository = { context -> AlarmRepositoryImpl(context) }
    var schedulerProvider: (Context) -> AlarmScheduler = { context -> AlarmSchedulerImpl(context) }
    var backgroundExecutor: Executor = SERIAL_EXECUTOR
    var elapsedRealtimeProvider: () -> Long = { SystemClock.elapsedRealtime() }
    var sdkIntProvider: () -> Int = { Build.VERSION.SDK_INT }
    var sentFromUidProvider: () -> Int = {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            runCatching { sentFromUid }.getOrDefault(Process.INVALID_UID)
        } else {
            Process.INVALID_UID
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action !in acceptedActions) return

        // Non-protected vendor quickboot broadcasts (fail-closed):
        // - On API 34+, reject any app UID (>= FIRST_APPLICATION_UID) immediately.
        //   If sender UID is verified system (0 until FIRST_APPLICATION_UID), allow.
        //   If sender UID is Process.INVALID_UID (-1, e.g. third-party sender without shareIdentity),
        //   require the real boot-uptime window (<= 5 minutes) just like API 26-33.
        // - Always allow at most once per process.
        if (action in QUICKBOOT_ACTIONS) {
            val verifiedSystemSender = if (sdkIntProvider() >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val senderUid = sentFromUidProvider()
                if (senderUid >= Process.FIRST_APPLICATION_UID) {
                    return
                }
                senderUid in 0 until Process.FIRST_APPLICATION_UID
            } else {
                false
            }
            if (!verifiedSystemSender && elapsedRealtimeProvider() > MAX_QUICKBOOT_UPTIME_MS) {
                return
            }
            if (!quickBootHandledThisProcess.compareAndSet(false, true)) {
                return
            }
        }

        val appContext = context.applicationContext ?: context
        val forceRecalculateRepeating =
            action == Intent.ACTION_TIME_CHANGED || action == Intent.ACTION_TIMEZONE_CHANGED
        val pendingResult = goAsync()
        val powerManager = appContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val wakeLock = powerManager?.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "QuranAlarm:BootReceiverWakeLock"
        )?.apply {
            setReferenceCounted(false)
            acquire(30_000L)
        }

        val work = Runnable {
            try {
                rescheduleAllAlarms(
                    context = appContext,
                    forceRecalculateRepeating = forceRecalculateRepeating,
                    shouldRestoreSession = !forceRecalculateRepeating
                )
            } finally {
                runCatching {
                    if (wakeLock?.isHeld == true) {
                        wakeLock.release()
                    }
                }
                pendingResult?.finish()
            }
        }

        if (pendingResult != null) {
            backgroundExecutor.execute(work)
        } else {
            work.run()
        }
    }

    @Synchronized
    fun rescheduleAllAlarms(
        context: Context,
        forceRecalculateRepeating: Boolean = false,
        shouldRestoreSession: Boolean = true
    ) {
        val repository = repositoryProvider(context)
        val scheduler = schedulerProvider(context)
        val activeAlarms = repository.getActiveAlarms()
        val now = System.currentTimeMillis()
        val alarmsToPersist = mutableListOf<AlarmItem>()

        for (alarm in activeAlarms) {
            val pendingSnooze = alarm.snoozeTriggerMillis?.takeIf { it > now }
            val hadExpiredSnooze = alarm.snoozeTriggerMillis != null && pendingSnooze == null
            val normalizedAlarm = if (hadExpiredSnooze) {
                alarm.copy(snoozeTriggerMillis = null)
            } else {
                alarm
            }

            val updatedAlarm = if (normalizedAlarm.repeatDays.isEmpty()) {
                val isExpired = (
                    normalizedAlarm.isOneShotExpired(now) ||
                        (hadExpiredSnooze && normalizedAlarm.explicitTriggerMillis == null)
                    ) && pendingSnooze == null
                if (isExpired) {
                    // One-shot alarm (or its snooze) elapsed while phone was powered off: do NOT ring as ghost alarm
                    val disabled = normalizedAlarm.copy(isEnabled = false, snoozeTriggerMillis = null)
                    alarmsToPersist.add(disabled)
                    null
                } else {
                    if (normalizedAlarm.explicitTriggerMillis == null && pendingSnooze == null) {
                        val withExplicit = normalizedAlarm.copy(explicitTriggerMillis = normalizedAlarm.getNextTriggerMillis(now))
                        alarmsToPersist.add(withExplicit)
                        withExplicit
                    } else {
                        if (normalizedAlarm != alarm) alarmsToPersist.add(normalizedAlarm)
                        normalizedAlarm
                    }
                }
            } else {
                val needsRepeatingRecalc = forceRecalculateRepeating ||
                    normalizedAlarm.explicitTriggerMillis == null ||
                    normalizedAlarm.explicitTriggerMillis <= now
                if (needsRepeatingRecalc) {
                    val nextTime = normalizedAlarm.copy(explicitTriggerMillis = null).getNextTriggerMillis(now)
                    val refreshed = normalizedAlarm.copy(explicitTriggerMillis = nextTime)
                    alarmsToPersist.add(refreshed)
                    refreshed
                } else {
                    if (normalizedAlarm != alarm) alarmsToPersist.add(normalizedAlarm)
                    normalizedAlarm
                }
            }
            if (updatedAlarm != null && updatedAlarm.isEnabled) {
                if (updatedAlarm.repeatDays.isNotEmpty() || !updatedAlarm.isOneShotExpired(now)) {
                    scheduler.schedule(updatedAlarm)
                }
                if (pendingSnooze != null) {
                    scheduler.scheduleSnooze(updatedAlarm, pendingSnooze)
                }
            }
        }

        if (alarmsToPersist.isNotEmpty()) {
            repository.saveAlarms(alarmsToPersist)
        }

        if (shouldRestoreSession) {
            restoreInterruptedSession(context)
        }
    }

    private fun restoreInterruptedSession(context: Context) {
        runCatching {
            val session = AlarmSessionStore.fromContext(context).loadSession() ?: return
            if (!session.active || session.alarmId < 0) return

            if (session.stage != AlarmSessionStore.STAGE_RINGING) {
                val payload = AlarmAlertIntentFactory.fromPersistedSession(session)
                AlarmForegroundService.enterSilentReadingSession(context, payload, notifyOngoing = true)
                return
            }

            if (sdkIntProvider() >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                // Android 15 prohibits launching foregroundServiceType="mediaPlayback" directly from BOOT_COMPLETED.
                val triggerAt = System.currentTimeMillis() + 1_500L
                val cal = Calendar.getInstance().apply { timeInMillis = triggerAt }
                val safeSurah = session.wirdSurahNumber?.takeIf { it in 1..114 }
                val maxAyahs = safeSurah?.let { com.quran.alarm.alarm.domain.model.QuranStructure.getSurahByNumber(it).ayahCount }
                val restoreAlarm = AlarmItem(
                    id = session.alarmId,
                    hour = cal.get(Calendar.HOUR_OF_DAY),
                    minute = cal.get(Calendar.MINUTE),
                    isEnabled = true,
                    isVibrationEnabled = session.isVibrate,
                    label = session.label,
                    targetPage = session.startPage.coerceIn(1, 604),
                    startPage = session.startPage.coerceIn(1, 604),
                    pageCount = session.pageCount.coerceIn(1, 604),
                    volumeLevel = session.volumeLevel.coerceIn(1, 100),
                    soundUri = session.soundUri,
                    explicitTriggerMillis = triggerAt,
                    wirdSurahNumber = safeSurah,
                    startAyah = if (maxAyahs != null) session.startAyah?.coerceIn(1, maxAyahs) else null,
                    dailyAyahCount = if (maxAyahs != null) session.dailyAyahCount?.coerceIn(1, maxAyahs) else null
                )
                schedulerProvider(context).scheduleSnooze(restoreAlarm, triggerAt)
                return
            }

            val restoreIntent = Intent(context, AlarmForegroundService::class.java).apply {
                action = AlarmForegroundService.ACTION_RESTORE_SESSION
            }
            ContextCompat.startForegroundService(context, restoreIntent)
        }
    }
}
