package com.quran.alarm.alarm.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import com.quran.alarm.R
import com.quran.alarm.alarm.audio.AlarmVibratorManager
import com.quran.alarm.alarm.audio.SmartAlarmAudioManager
import com.quran.alarm.alarm.audio.VolumeEnforcer
import com.quran.alarm.alarm.data.device.OemDeviceHelper
import com.quran.alarm.alarm.data.repository.AlarmRepositoryImpl
import com.quran.alarm.alarm.data.scheduler.AlarmSchedulerImpl
import com.quran.alarm.alarm.data.storage.AlarmSessionStore
import com.quran.alarm.alarm.data.storage.PersistedAlarmSession
import com.quran.alarm.alarm.domain.repository.AlarmRepository
import com.quran.alarm.alarm.domain.scheduler.AlarmScheduler
import com.quran.alarm.ui.AlarmAlertActivity
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Foreground service that plays the alarm sound, vibrates continuously, enforces target volume,
 * and maintains the lockscreen anti-bypass watchdog across both RINGING and MUSHAF_READING stages.
 *
 * Complies with Android 14/15 (`targetSdk = 35`) foreground service type policy:
 * - Uses `FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK` strictly while alarm audio is ringing.
 * - Transitions to `FOREGROUND_SERVICE_TYPE_SPECIAL_USE` (`quran_alarm_wird_lock`) as soon as audio
 *   is silenced for Mushaf recitation, keeping the anti-bypass watchdog and BAL exemption alive
 *   until Wird completion or Snooze without holding `mediaPlayback` silently.
 */
class AlarmForegroundService : Service() {

    companion object {
        const val ACTION_START_ALARM = "com.quran.alarm.ACTION_START_ALARM"
        const val ACTION_STOP_ALARM = "com.quran.alarm.ACTION_STOP_ALARM"
        const val ACTION_SILENCE_RINGING = "com.quran.alarm.ACTION_SILENCE_RINGING"
        const val ACTION_RESTORE_SESSION = "com.quran.alarm.ACTION_RESTORE_SESSION"
        const val ACTION_ALERT_VISIBLE = "com.quran.alarm.ACTION_ALERT_VISIBLE"

        const val EXTRA_ALARM_ID = AlarmAlertIntentFactory.EXTRA_ALARM_ID
        const val EXTRA_ALARM_LABEL = AlarmAlertIntentFactory.EXTRA_ALARM_LABEL
        const val EXTRA_TARGET_PAGE = AlarmAlertIntentFactory.EXTRA_TARGET_PAGE
        const val EXTRA_START_PAGE = AlarmAlertIntentFactory.EXTRA_START_PAGE
        const val EXTRA_PAGE_COUNT = AlarmAlertIntentFactory.EXTRA_PAGE_COUNT
        const val EXTRA_VOLUME_LEVEL = AlarmAlertIntentFactory.EXTRA_VOLUME_LEVEL
        const val EXTRA_IS_VIBRATE = AlarmAlertIntentFactory.EXTRA_IS_VIBRATE
        const val EXTRA_SOUND_URI = AlarmAlertIntentFactory.EXTRA_SOUND_URI
        const val EXTRA_WIRD_SURAH_NUMBER = AlarmAlertIntentFactory.EXTRA_WIRD_SURAH_NUMBER
        const val EXTRA_START_AYAH = AlarmAlertIntentFactory.EXTRA_START_AYAH
        const val EXTRA_DAILY_AYAH_COUNT = AlarmAlertIntentFactory.EXTRA_DAILY_AYAH_COUNT
        const val EXTRA_SUPPRESS_ACTIVITY_LAUNCH = "com.quran.alarm.EXTRA_SUPPRESS_ACTIVITY_LAUNCH"

        const val NOTIFICATION_ID = 1001
        const val CHANNEL_ID = "quran_alarm_channel"
        const val CHANNEL_NAME = "منبه القرآن الكريم"
        const val CHANNEL_ONGOING_ID = "quran_alarm_ongoing_channel"
        const val CHANNEL_ONGOING_NAME = "حالة المنبه النشط"
        const val SESSION_PREFS = AlarmSessionStore.PREFS_NAME
        private const val WAKE_LOCK_TIMEOUT_MS = 10 * 60 * 1000L
        private const val WAKE_LOCK_RENEW_INTERVAL_MS = 5 * 60 * 1000L
        private const val DEFERRED_SNOOZE_MS = 5 * 60_000L
        internal const val MAX_AGGRESSIVE_RELAUNCH_ATTEMPTS = 8

        @Volatile
        var isAlarmRingingGlobally: Boolean = false

        @Volatile
        var isReadingSessionActiveGlobally: Boolean = false

        @Volatile
        var activeSessionAlarmId: Int? = null

        @Volatile
        private var isForegroundRingingInstanceRunning: Boolean = false

        @Volatile
        private var isForegroundInstanceRunning: Boolean = false

        @JvmStatic
        fun isSessionLockActive(): Boolean =
            isAlarmRingingGlobally || isReadingSessionActiveGlobally

        fun resetGlobalStateForTesting() {
            isAlarmRingingGlobally = false
            isReadingSessionActiveGlobally = false
            activeSessionAlarmId = null
            isForegroundRingingInstanceRunning = false
            isForegroundInstanceRunning = false
        }

        fun enterSilentReadingSession(
            context: Context,
            payload: AlarmAlertPayload,
            notifyOngoing: Boolean = true
        ): AlarmAlertPayload {
            val store = AlarmSessionStore.fromContext(context)
            isAlarmRingingGlobally = false
            isReadingSessionActiveGlobally = true
            activeSessionAlarmId = payload.alarmId
            store.markReadingStage(
                alarmId = payload.alarmId,
                label = payload.label,
                startPage = payload.startPage,
                pageCount = payload.pageCount,
                wirdSurahNumber = payload.wirdSurahNumber,
                startAyah = payload.startAyah,
                dailyAyahCount = payload.dailyAyahCount
            )
            val resolved = store.loadSession()?.let { AlarmAlertIntentFactory.fromPersistedSession(it) } ?: payload
            if (notifyOngoing) {
                ensureNotificationChannels(context)
                val readingNotification = buildServiceNotification(
                    context = context,
                    payload = resolved,
                    isReading = true,
                    silentOngoing = true
                )
                context.getSystemService(NotificationManager::class.java)
                    ?.notify(NOTIFICATION_ID, readingNotification)
            }
            return resolved
        }

        fun clearActiveSession(context: Context) {
            isAlarmRingingGlobally = false
            isReadingSessionActiveGlobally = false
            activeSessionAlarmId = null
            isForegroundRingingInstanceRunning = false
            isForegroundInstanceRunning = false
            runCatching { AlarmSessionStore.fromContext(context).clearSession() }
            runCatching {
                context.getSystemService(NotificationManager::class.java)?.cancel(NOTIFICATION_ID)
            }
            runCatching {
                context.stopService(Intent(context, AlarmForegroundService::class.java))
            }
        }

        fun isServiceCurrentlyRinging(): Boolean = isForegroundRingingInstanceRunning

        fun isServiceRunning(): Boolean = isForegroundInstanceRunning

        fun ensureNotificationChannels(context: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    CHANNEL_NAME,
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "قناة إشعارات رنين منبه القرآن الكريم فائقة الأولوية"
                    setBypassDnd(true)
                    lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                    enableVibration(true)
                    setSound(null, null)
                }
                val ongoingChannel = NotificationChannel(
                    CHANNEL_ONGOING_ID,
                    CHANNEL_ONGOING_NAME,
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "إشعار صامت عند فتح شاشة المنبه أو أثناء قراءة الورد"
                    lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                    enableVibration(false)
                    setSound(null, null)
                    setShowBadge(false)
                }
                val manager = context.getSystemService(NotificationManager::class.java)
                manager?.createNotificationChannel(channel)
                manager?.createNotificationChannel(ongoingChannel)
            }
        }

        fun buildServiceNotification(
            context: Context,
            payload: AlarmAlertPayload,
            isReading: Boolean,
            silentOngoing: Boolean
        ): Notification {
            val endPage = AlarmAlertIntentFactory.computeEndPage(payload.startPage, payload.pageCount)
            val alertIntent = AlarmAlertIntentFactory.buildAlertIntent(
                context = context,
                alarmId = payload.alarmId,
                label = payload.label,
                targetPage = payload.startPage,
                startPage = payload.startPage,
                pageCount = payload.pageCount,
                isSnoozeEnabled = true,
                isFreshTrigger = false,
                wirdSurahNumber = payload.wirdSurahNumber,
                startAyah = payload.startAyah,
                dailyAyahCount = payload.dailyAyahCount
            )
            val pendingIntent = PendingIntent.getActivity(
                context,
                payload.alarmId + 300_000,
                alertIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val title = if (isReading) "قراءة الورد القرآني جارية" else "منبه القرآن الكريم"
            val text = if (isReading) {
                "${payload.label} - صفحة ${payload.startPage} إلى $endPage"
            } else {
                "${payload.label} - الورد: صفحة ${payload.startPage} إلى $endPage"
            }
            val channelId = if (silentOngoing) CHANNEL_ONGOING_ID else CHANNEL_ID

            // Privacy-safe public lockscreen version that omits user's custom alarm label when sensitive content is hidden
            val publicVersion = NotificationCompat.Builder(context, channelId)
                .setSmallIcon(R.drawable.ic_stat_quran_alarm)
                .setContentTitle(title)
                .setContentText(if (isReading) "يرجى إتمام قراءة الورد القرآني" else "حان موعد الورد القرآني")
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setOngoing(true)
                .build()

            val builder = NotificationCompat.Builder(context, channelId)
                .setSmallIcon(R.drawable.ic_stat_quran_alarm)
                .setContentTitle(title)
                .setContentText(text)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setPublicVersion(publicVersion)
                .setOngoing(true)
                .setAutoCancel(false)
                .setContentIntent(pendingIntent)

            if (silentOngoing) {
                builder
                    .setPriority(NotificationCompat.PRIORITY_LOW)
                    .setSilent(true)
                    .setOnlyAlertOnce(true)
            } else {
                builder.setPriority(if (isReading) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_MAX)
                if (isReading) {
                    builder.setOnlyAlertOnce(true)
                } else {
                    builder.setFullScreenIntent(pendingIntent, true)
                }
            }
            return builder.build()
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private lateinit var audioManager: SmartAlarmAudioManager
    private lateinit var vibratorManager: AlarmVibratorManager
    private lateinit var volumeEnforcer: VolumeEnforcer
    private lateinit var sessionStore: AlarmSessionStore

    private val serviceJob = SupervisorJob()
    private val serviceScope = CoroutineScope(Dispatchers.Main + serviceJob)
    internal var repositoryProvider: (Context) -> AlarmRepository = { AlarmRepositoryImpl(it) }
    internal var schedulerProvider: (Context) -> AlarmScheduler = { AlarmSchedulerImpl(it) }
    internal var ioDispatcher: CoroutineDispatcher = Dispatchers.IO
    private var isAlarmRinging = false
    private var isSessionActive = false
    private var hasCalledStartForeground = false
    private var isAudioDeferredByCall = false
    private var activeSoundUri: String? = null
    private var activeVolumeLevel: Int = 100
    private var activeIsVibrate: Boolean = true
    private var activePayload: AlarmAlertPayload? = null
    private var watchdogJob: Job? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        audioManager = SmartAlarmAudioManager(this, externalScope = serviceScope)
        vibratorManager = AlarmVibratorManager(this)
        volumeEnforcer = VolumeEnforcer(this)
        sessionStore = AlarmSessionStore.fromContext(this)
        ensureNotificationChannels(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null || intent.action == ACTION_RESTORE_SESSION) {
            val suppressLaunch = intent?.getBooleanExtra(EXTRA_SUPPRESS_ACTIVITY_LAUNCH, false) == true
            return handleRestoreSession(suppressActivityLaunch = suppressLaunch)
        }

        when (intent.action) {
            ACTION_ALERT_VISIBLE -> {
                val payload = activePayload
                if (payload != null && isAlarmRinging && AlarmAlertActivity.isActivityFocused) {
                    val silentNotification = buildServiceNotification(
                        context = this,
                        payload = payload,
                        isReading = false,
                        silentOngoing = true
                    )
                    getSystemService(NotificationManager::class.java)
                        ?.notify(NOTIFICATION_ID, silentNotification)
                    return if (payload.alarmId >= 0) START_STICKY else START_NOT_STICKY
                }
                if (!isSessionActive && !isAlarmRinging) {
                    ensureForegroundBeforeEarlyStop()
                    stopAlarmAndSelf()
                    return START_NOT_STICKY
                }
                return START_STICKY
            }
            ACTION_SILENCE_RINGING -> {
                val parsedPayload = AlarmAlertIntentFactory.parsePayload(
                    intent = intent,
                    fallbackAlarmId = activeSessionAlarmId ?: AlarmAlertIntentFactory.INVALID_ALARM_ID
                )
                // Never allow a preview silence request (alarmId < 0) to silence an active real alarm!
                if (parsedPayload.alarmId < 0) {
                    val activeRealSession = isSessionLockActive() && (activeSessionAlarmId ?: -1) >= 0
                    if (activeRealSession) {
                        return START_STICKY
                    }
                    isAlarmRinging = false
                    isAudioDeferredByCall = false
                    pauseRingingOutputs()
                    releaseWakeLock()
                    isSessionActive = false
                    ensureForegroundBeforeEarlyStop()
                    stopAlarmAndSelf()
                    return START_NOT_STICKY
                }

                isAlarmRingingGlobally = false
                isForegroundRingingInstanceRunning = false
                isAlarmRinging = false
                isAudioDeferredByCall = false
                pauseRingingOutputs()
                releaseWakeLock()

                val resolved = enterSilentReadingSession(this, parsedPayload, notifyOngoing = false)
                isSessionActive = true
                isForegroundInstanceRunning = true
                activePayload = resolved
                val readingNotification = buildServiceNotification(
                    context = this,
                    payload = resolved,
                    isReading = true,
                    silentOngoing = true
                )
                startForegroundCompat(readingNotification, isReading = true)
                ensureWatchdogRunning(resolved)
                return START_STICKY
            }
            ACTION_STOP_ALARM -> {
                activePayload = null
                isAlarmRingingGlobally = false
                isReadingSessionActiveGlobally = false
                activeSessionAlarmId = null
                isForegroundRingingInstanceRunning = false
                isForegroundInstanceRunning = false
                isAlarmRinging = false
                isSessionActive = false
                isAudioDeferredByCall = false
                sessionStore.clearSession()
                watchdogJob?.cancel()
                watchdogJob = null
                pauseRingingOutputs()
                ensureForegroundBeforeEarlyStop()
                stopAlarmAndSelf()
                return START_NOT_STICKY
            }
            ACTION_START_ALARM, null -> {
                val payload = AlarmAlertIntentFactory.parsePayload(intent)
                val alarmId = payload.alarmId
                if (alarmId == AlarmAlertIntentFactory.INVALID_ALARM_ID) {
                    if (!isSessionActive && !isAlarmRinging) {
                        ensureForegroundBeforeEarlyStop()
                        stopAlarmAndSelf()
                        return START_NOT_STICKY
                    }
                    return START_STICKY
                }

                val isPreview = alarmId < 0
                val currentSessionId = activeSessionAlarmId ?: sessionStore.loadSession()?.alarmId
                if (!isPreview &&
                    isSessionLockActive() &&
                    currentSessionId != null &&
                    currentSessionId >= 0 &&
                    currentSessionId != alarmId
                ) {
                    // Preserve active alarm/reading session and defer the colliding alarm.
                    // If the service was freshly started, call startForeground now and defer stopSelf
                    // until the IO save + scheduleSnooze finishes so onDestroy does not cancel it.
                    if (!hasCalledStartForeground) {
                        ensureForegroundBeforeEarlyStop()
                        deferCollidingAlarm(alarmId, stopAfterDefer = true)
                        return START_NOT_STICKY
                    }
                    deferCollidingAlarm(alarmId, stopAfterDefer = false)
                    return START_STICKY
                }
                if (isPreview && isSessionLockActive() && currentSessionId != null && currentSessionId >= 0) {
                    if (!hasCalledStartForeground) {
                        ensureForegroundBeforeEarlyStop()
                        stopAlarmAndSelf()
                        return START_NOT_STICKY
                    }
                    return START_STICKY
                }

                activeSoundUri = payload.soundUri
                activeVolumeLevel = payload.volumeLevel
                activeIsVibrate = payload.isVibrate
                activePayload = payload

                if (isPreview) {
                    isAlarmRinging = true
                    isForegroundInstanceRunning = true
                    val notification = buildServiceNotification(
                        context = this,
                        payload = payload,
                        isReading = false,
                        silentOngoing = true
                    )
                    startForegroundCompat(notification, isReading = false)
                    if (!OemDeviceHelper.isPhoneCallActive(this)) {
                        startRingingOutputs(payload.volumeLevel, payload.soundUri, payload.isVibrate)
                    }
                    launchAlarmActivity(payload)
                    return START_NOT_STICKY
                }

                isAlarmRingingGlobally = true
                isReadingSessionActiveGlobally = false
                activeSessionAlarmId = alarmId
                isForegroundRingingInstanceRunning = true
                isForegroundInstanceRunning = true
                isAlarmRinging = true
                isSessionActive = true
                AlarmAlertActivity.isDismissedOrSnoozedGlobally = false

                sessionStore.saveSession(
                    PersistedAlarmSession(
                        active = true,
                        stage = AlarmSessionStore.STAGE_RINGING,
                        alarmId = alarmId,
                        label = payload.label,
                        startPage = payload.startPage,
                        pageCount = payload.pageCount,
                        volumeLevel = payload.volumeLevel,
                        isVibrate = payload.isVibrate,
                        soundUri = payload.soundUri,
                        wirdSurahNumber = payload.wirdSurahNumber,
                        startAyah = payload.startAyah,
                        dailyAyahCount = payload.dailyAyahCount
                    )
                )

                startForegroundForRinging(payload)
                acquireWakeLock()

                if (OemDeviceHelper.isPhoneCallActive(this)) {
                    isAudioDeferredByCall = true
                } else {
                    isAudioDeferredByCall = false
                    startRingingOutputs(payload.volumeLevel, payload.soundUri, payload.isVibrate)
                }

                launchAlarmActivity(payload)

                watchdogJob?.cancel()
                watchdogJob = startWatchdog(payload)
            }
        }

        return START_STICKY
    }

    private fun handleRestoreSession(suppressActivityLaunch: Boolean = false): Int {
        val restored = sessionStore.loadSession()
        if (restored != null && restored.alarmId >= 0) {
            val payload = AlarmAlertIntentFactory.fromPersistedSession(restored)
            activeSessionAlarmId = restored.alarmId
            activeSoundUri = restored.soundUri
            activeVolumeLevel = restored.volumeLevel
            activeIsVibrate = restored.isVibrate

            if (restored.stage == AlarmSessionStore.STAGE_RINGING) {
                activePayload = payload
                isAlarmRingingGlobally = true
                isReadingSessionActiveGlobally = false
                isForegroundRingingInstanceRunning = true
                isForegroundInstanceRunning = true
                isAlarmRinging = true
                isSessionActive = true
                AlarmAlertActivity.isDismissedOrSnoozedGlobally = false

                startForegroundForRinging(payload)
                acquireWakeLock()
                if (OemDeviceHelper.isPhoneCallActive(this)) {
                    isAudioDeferredByCall = true
                } else {
                    isAudioDeferredByCall = false
                    startRingingOutputs(restored.volumeLevel, restored.soundUri, restored.isVibrate)
                }
                if (!suppressActivityLaunch) {
                    launchAlarmActivity(payload)
                }
                ensureWatchdogRunning(payload)
                return START_STICKY
            } else {
                // Silent Mushaf reading stage: run under specialUse FGS so Watchdog & BAL stay active without mediaPlayback!
                val resolved = enterSilentReadingSession(this, payload, notifyOngoing = false)
                activePayload = resolved
                isAlarmRinging = false
                isForegroundRingingInstanceRunning = false
                isForegroundInstanceRunning = true
                isSessionActive = true
                isAudioDeferredByCall = false
                AlarmAlertActivity.isDismissedOrSnoozedGlobally = false
                val readingNotification = buildServiceNotification(
                    context = this,
                    payload = resolved,
                    isReading = true,
                    silentOngoing = true
                )
                startForegroundCompat(readingNotification, isReading = true)
                if (!suppressActivityLaunch) {
                    launchAlarmActivity(resolved)
                }
                ensureWatchdogRunning(resolved)
                return START_STICKY
            }
        }
        ensureForegroundBeforeEarlyStop()
        stopAlarmAndSelf()
        return START_NOT_STICKY
    }

    private fun ensureWatchdogRunning(payload: AlarmAlertPayload) {
        if (watchdogJob?.isActive != true) {
            watchdogJob = startWatchdog(payload)
        }
    }

    private fun startRingingOutputs(volumeLevel: Int, soundUri: String?, isVibrate: Boolean) {
        volumeEnforcer.startEnforcing(volumeLevel)
        audioManager.startAlarm(
            soundUriString = soundUri,
            volumeLevel = volumeLevel,
            manageSystemStreamVolume = false
        )
        if (isVibrate) {
            vibratorManager.startVibration()
        }
    }

    private fun pauseRingingOutputs() {
        volumeEnforcer.stopEnforcing()
        audioManager.stopAlarm()
        vibratorManager.stopVibration()
    }

    private fun deferCollidingAlarm(alarmId: Int, stopAfterDefer: Boolean) {
        serviceScope.launch {
            try {
                withContext(ioDispatcher) {
                    runCatching {
                        val repo = repositoryProvider(this@AlarmForegroundService)
                        val scheduler = schedulerProvider(this@AlarmForegroundService)
                        val alarm = repo.getAlarmById(alarmId) ?: return@runCatching
                        val snoozeTime = System.currentTimeMillis() + DEFERRED_SNOOZE_MS
                        val deferred = alarm.copy(isEnabled = true, snoozeTriggerMillis = snoozeTime)
                        repo.saveAlarm(deferred)
                        scheduler.scheduleSnooze(deferred, snoozeTime)
                    }
                }
            } finally {
                if (stopAfterDefer && !isSessionActive && !isAlarmRinging) {
                    stopAlarmAndSelf()
                }
            }
        }
    }

    private fun startWatchdog(payload: AlarmAlertPayload): Job {
        return serviceScope.launch {
            val backoffStepsMs = longArrayOf(800L, 1_500L, 2_500L, 5_500L, 15_000L, 30_000L, 60_000L)
            var consecutiveInvisibleAttempts = 0
            var lastWakeLockRenewMs = System.currentTimeMillis()
            while (isSessionActive && isSessionLockActive()) {
                val loopDelay = if (AlarmAlertActivity.isActivityVisible) {
                    1_000L
                } else {
                    backoffStepsMs[consecutiveInvisibleAttempts.coerceAtMost(backoffStepsMs.lastIndex)]
                }
                delay(loopDelay)

                try {
                    val callActive = OemDeviceHelper.isPhoneCallActive(this@AlarmForegroundService)
                    if (isAlarmRinging) {
                        if (callActive && !isAudioDeferredByCall) {
                            isAudioDeferredByCall = true
                            pauseRingingOutputs()
                        } else if (!callActive && isAudioDeferredByCall) {
                            isAudioDeferredByCall = false
                            startRingingOutputs(activeVolumeLevel, activeSoundUri, activeIsVibrate)
                        } else if (!callActive) {
                            volumeEnforcer.enforceTargetVolume()
                        }
                        if (System.currentTimeMillis() - lastWakeLockRenewMs >= WAKE_LOCK_RENEW_INTERVAL_MS) {
                            acquireWakeLock()
                            lastWakeLockRenewMs = System.currentTimeMillis()
                        }
                    }

                    if (isSessionActive &&
                        isSessionLockActive() &&
                        !AlarmAlertActivity.isActivityVisible &&
                        !AlarmAlertActivity.isDismissedOrSnoozedGlobally &&
                        !callActive
                    ) {
                        val currentPayload = activePayload ?: payload
                        if (isAlarmRinging) {
                            // Re-assert high-priority full-screen notification if activity was occluded or dismissed
                            val fullScreenNotification = buildServiceNotification(
                                context = this@AlarmForegroundService,
                                payload = currentPayload,
                                isReading = false,
                                silentOngoing = false
                            )
                            getSystemService(NotificationManager::class.java)
                                ?.notify(NOTIFICATION_ID, fullScreenNotification)
                        }
                        if (consecutiveInvisibleAttempts < MAX_AGGRESSIVE_RELAUNCH_ATTEMPTS) {
                            launchAlarmActivity(currentPayload)
                        }
                        consecutiveInvisibleAttempts++
                    } else if (!callActive) {
                        consecutiveInvisibleAttempts = 0
                    }
                } catch (t: Throwable) {
                    Log.e("AlarmForegroundService", "Watchdog loop safe catch: ${t.message}")
                }
            }
        }
    }

    private fun launchAlarmActivity(payload: AlarmAlertPayload) {
        val alertIntent = AlarmAlertIntentFactory.buildAlertIntent(
            context = this,
            alarmId = payload.alarmId,
            label = payload.label,
            targetPage = payload.startPage,
            startPage = payload.startPage,
            pageCount = payload.pageCount,
            isSnoozeEnabled = true,
            isFreshTrigger = false,
            reorderToFront = true,
            wirdSurahNumber = payload.wirdSurahNumber,
            startAyah = payload.startAyah,
            dailyAyahCount = payload.dailyAyahCount
        )
        AlarmAlertIntentFactory.launchActivityWithBalFallback(
            context = this,
            alertIntent = alertIntent,
            pendingIntentRequestCode = payload.alarmId + 400_000
        )
    }

    private fun startForegroundForRinging(payload: AlarmAlertPayload) {
        // Always attach fullScreenIntent when ringing starts; never suppress it based on stale static flags.
        val notification = buildServiceNotification(
            context = this,
            payload = payload,
            isReading = false,
            silentOngoing = false
        )
        startForegroundCompat(notification, isReading = false)
    }

    private fun ensureForegroundBeforeEarlyStop() {
        if (hasCalledStartForeground) return
        val fallbackNotification = NotificationCompat.Builder(this, CHANNEL_ONGOING_ID)
            .setSmallIcon(R.drawable.ic_stat_quran_alarm)
            .setContentTitle("منبه القرآن الكريم")
            .setContentText("جاري إنهاء التنبيه...")
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setSilent(true)
            .build()
        startForegroundCompat(fallbackNotification, isReading = true)
    }

    private fun startForegroundCompat(notification: Notification, isReading: Boolean = false) {
        hasCalledStartForeground = true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val fgsType = if (isReading) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            } else {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            }
            startForeground(NOTIFICATION_ID, notification, fgsType)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            if (isReading) {
                startForeground(NOTIFICATION_ID, notification)
            } else {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                )
            }
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun acquireWakeLock() {
        if (wakeLock == null) {
            val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = powerManager.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "QuranAlarm:ForegroundServiceWakeLock"
            )
        }
        try {
            wakeLock?.acquire(WAKE_LOCK_TIMEOUT_MS)
        } catch (_: Exception) {}
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
        wakeLock = null
    }

    private fun stopAlarmAndSelf() {
        releaseWakeLock()
        stopForeground(STOP_FOREGROUND_REMOVE)
        getSystemService(NotificationManager::class.java)?.cancel(NOTIFICATION_ID)
        stopSelf()
    }

    override fun onDestroy() {
        isAlarmRingingGlobally = false
        isForegroundRingingInstanceRunning = false
        isForegroundInstanceRunning = false
        isReadingSessionActiveGlobally = false
        activeSessionAlarmId = null
        hasCalledStartForeground = false
        isAlarmRinging = false
        isSessionActive = false
        activePayload = null
        watchdogJob?.cancel()
        watchdogJob = null
        serviceJob.cancel()
        volumeEnforcer.stopEnforcing()
        audioManager.destroy()
        vibratorManager.stopVibration()
        releaseWakeLock()
        super.onDestroy()
    }
}
