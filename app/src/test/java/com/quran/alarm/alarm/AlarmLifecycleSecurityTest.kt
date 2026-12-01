package com.quran.alarm.alarm

import android.app.Service
import android.content.Intent
import android.os.Process
import com.quran.alarm.alarm.data.storage.AlarmSessionStore
import com.quran.alarm.alarm.data.storage.PersistedAlarmSession
import com.quran.alarm.alarm.domain.model.AlarmItem
import com.quran.alarm.alarm.domain.repository.AlarmRepository
import com.quran.alarm.alarm.domain.scheduler.AlarmScheduler
import com.quran.alarm.alarm.receiver.AlarmReceiver
import com.quran.alarm.alarm.receiver.BootReceiver
import com.quran.alarm.alarm.service.AlarmAlertIntentFactory
import com.quran.alarm.alarm.service.AlarmForegroundService
import com.quran.alarm.ui.AlarmAlertActivity
import kotlinx.coroutines.Dispatchers
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.Executor

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AlarmLifecycleSecurityTest {

    @Before
    fun setUp() {
        AlarmForegroundService.resetGlobalStateForTesting()
        AlarmAlertActivity.isActivityVisible = false
        AlarmAlertActivity.isActivityFocused = false
        AlarmAlertActivity.isDismissedOrSnoozedGlobally = false
        BootReceiver.resetQuickBootGuardForTesting()
        AlarmSessionStore.fromContext(RuntimeEnvironment.getApplication()).clearSession()
    }

    @After
    fun tearDown() {
        AlarmForegroundService.resetGlobalStateForTesting()
        AlarmAlertActivity.isActivityVisible = false
        AlarmAlertActivity.isActivityFocused = false
        AlarmAlertActivity.isDismissedOrSnoozedGlobally = false
        AlarmSessionStore.fromContext(RuntimeEnvironment.getApplication()).clearSession()
    }

    @Test
    fun startAlarm_alwaysAttachesFullScreenIntent_evenIfStaticIsActivityVisibleIsStaleTrue() {
        val context = RuntimeEnvironment.getApplication()
        // Simulate stale static flag from a prior killed/recreated activity
        AlarmAlertActivity.isActivityVisible = true

        val controller = Robolectric.buildService(AlarmForegroundService::class.java).create()
        val service = controller.get()
        val intent = AlarmAlertIntentFactory.buildStartServiceIntent(
            context = context,
            alarmId = 42,
            label = "ورد الفجر",
            targetPage = 1,
            startPage = 1,
            pageCount = 2,
            volumeLevel = 80,
            isVibrate = false,
            soundUri = null
        )

        val result = service.onStartCommand(intent, 0, 1)
        assertEquals(Service.START_STICKY, result)

        val shadowService = shadowOf(service)
        val notification = shadowService.lastForegroundNotification
        assertNotNull("Service must call startForeground on ACTION_START_ALARM", notification)
        assertNotNull(
            "fullScreenIntent must NEVER be stripped by stale isActivityVisible flag",
            notification.fullScreenIntent
        )
        assertTrue(AlarmForegroundService.isServiceCurrentlyRinging())
        assertTrue(AlarmForegroundService.isServiceRunning())

        controller.destroy()
    }

    @Test
    fun silenceRinging_keepsForegroundServiceAliveInReadingMode_forWatchdogAndAntiBypass() {
        val context = RuntimeEnvironment.getApplication()
        val controller = Robolectric.buildService(AlarmForegroundService::class.java).create()
        val service = controller.get()

        val startIntent = AlarmAlertIntentFactory.buildStartServiceIntent(
            context = context,
            alarmId = 55,
            label = "ورد الصباح",
            targetPage = 10,
            startPage = 10,
            pageCount = 3,
            volumeLevel = 90,
            isVibrate = false,
            soundUri = null
        )
        service.onStartCommand(startIntent, 0, 1)

        val silenceIntent = AlarmAlertIntentFactory.buildSilenceServiceIntent(
            context = context,
            alarmId = 55,
            label = "ورد الصباح",
            startPage = 10,
            pageCount = 3
        )
        val result = service.onStartCommand(silenceIntent, 0, 2)

        assertEquals(Service.START_STICKY, result)
        assertFalse("Ringing flag must be cleared when entering reading mode", AlarmForegroundService.isServiceCurrentlyRinging())
        assertTrue("Service must stay running in specialUse mode during MUSHAF_READING", AlarmForegroundService.isServiceRunning())
        assertTrue("Reading session lock must remain active", AlarmForegroundService.isReadingSessionActiveGlobally)
        assertTrue("Session lock must remain active", AlarmForegroundService.isSessionLockActive())
        assertFalse("Service must NOT stopSelf when transitioning to MUSHAF_READING", shadowOf(service).isStoppedBySelf)

        controller.destroy()
    }

    @Test
    fun earlyStopPaths_callStartForegroundBeforeStopSelf_preventingFgsCrash() {
        val context = RuntimeEnvironment.getApplication()

        // Case 1: ACTION_RESTORE_SESSION with no active session
        val restoreController = Robolectric.buildService(AlarmForegroundService::class.java).create()
        val restoreService = restoreController.get()
        restoreService.onStartCommand(
            Intent(context, AlarmForegroundService::class.java).apply {
                action = AlarmForegroundService.ACTION_RESTORE_SESSION
            },
            0,
            1
        )
        assertEquals(
            "Empty restore path must call startForeground before stopSelf to avoid ForegroundServiceDidNotStartInTimeException",
            AlarmForegroundService.NOTIFICATION_ID,
            shadowOf(restoreService).lastForegroundNotificationId
        )
        assertTrue(shadowOf(restoreService).isForegroundStopped)
        assertTrue(shadowOf(restoreService).isStoppedBySelf)
        restoreController.destroy()

        // Case 2: ACTION_START_ALARM with INVALID_ALARM_ID
        val invalidController = Robolectric.buildService(AlarmForegroundService::class.java).create()
        val invalidService = invalidController.get()
        invalidService.onStartCommand(
            Intent(context, AlarmForegroundService::class.java).apply {
                action = AlarmForegroundService.ACTION_START_ALARM
            },
            0,
            1
        )
        assertEquals(
            "Invalid alarmId path must call startForeground before stopSelf",
            AlarmForegroundService.NOTIFICATION_ID,
            shadowOf(invalidService).lastForegroundNotificationId
        )
        assertTrue(shadowOf(invalidService).isForegroundStopped)
        assertTrue(shadowOf(invalidService).isStoppedBySelf)
        invalidController.destroy()
    }

    @Test
    fun alertVisibleAction_ignoresUnfocusedActivity_andOnlyDowngradesWhenFocused() {
        val context = RuntimeEnvironment.getApplication()
        val controller = Robolectric.buildService(AlarmForegroundService::class.java).create()
        val service = controller.get()

        service.onStartCommand(
            AlarmAlertIntentFactory.buildStartServiceIntent(
                context = context,
                alarmId = 77,
                label = "منبه تجريبي",
                targetPage = 1,
                startPage = 1,
                pageCount = 1,
                volumeLevel = 70,
                isVibrate = false,
                soundUri = null
            ),
            0,
            1
        )

        val nm = shadowOf(context.getSystemService(android.app.NotificationManager::class.java))
        // Unfocused activity: ACTION_ALERT_VISIBLE must NOT replace notification with silentOngoing
        AlarmAlertActivity.isActivityFocused = false
        service.onStartCommand(
            Intent(context, AlarmForegroundService::class.java).apply {
                action = AlarmForegroundService.ACTION_ALERT_VISIBLE
            },
            0,
            2
        )
        val afterUnfocused = nm.getNotification(AlarmForegroundService.NOTIFICATION_ID)
        assertNotNull(afterUnfocused)
        assertNotNull("Unfocused ACTION_ALERT_VISIBLE must keep fullScreenIntent intact", afterUnfocused.fullScreenIntent)

        // Focused activity: ACTION_ALERT_VISIBLE downgrades to silent ongoing notification
        AlarmAlertActivity.isActivityFocused = true
        service.onStartCommand(
            Intent(context, AlarmForegroundService::class.java).apply {
                action = AlarmForegroundService.ACTION_ALERT_VISIBLE
            },
            0,
            3
        )
        val downgraded = nm.getNotification(AlarmForegroundService.NOTIFICATION_ID)
        assertNotNull("Focused ACTION_ALERT_VISIBLE should post silent ongoing notification", downgraded)
        assertNull("Downgraded ongoing notification should not have fullScreenIntent", downgraded.fullScreenIntent)

        controller.destroy()
    }

    @Test
    @Config(sdk = [33])
    fun bootReceiver_onApi33_rejectsSpoofedQuickbootAfterBootWindow() {
        val scheduled = mutableListOf<AlarmItem>()
        val repo = object : AlarmRepository {
            private val items = mutableMapOf(
                10 to AlarmItem(id = 10, timeInMillis = System.currentTimeMillis() + 3_600_000L, isEnabled = true)
            )
            override fun saveAlarm(alarm: AlarmItem) { items[alarm.id] = alarm }
            override fun getAllAlarms(): List<AlarmItem> = items.values.toList()
            override fun getActiveAlarms(): List<AlarmItem> = items.values.filter { it.isEnabled }
            override fun getAlarmById(id: Int): AlarmItem? = items[id]
            override fun deleteAlarm(id: Int) { items.remove(id) }
        }
        val scheduler = object : AlarmScheduler {
            override fun schedule(item: AlarmItem) { scheduled.add(item) }
            override fun cancel(item: AlarmItem) {}
            override fun cancel(alarmId: Int) {}
        }

        val spoofedReceiver = BootReceiver().apply {
            repositoryProvider = { repo }
            schedulerProvider = { scheduler }
            backgroundExecutor = Executor { it.run() }
            elapsedRealtimeProvider = { BootReceiver.MAX_QUICKBOOT_UPTIME_MS + 60_000L }
        }
        spoofedReceiver.onReceive(RuntimeEnvironment.getApplication(), Intent(BootReceiver.ACTION_QUICKBOOT_POWERON))
        assertTrue("Spoofed QUICKBOOT_POWERON long after boot must be rejected on API <= 33", scheduled.isEmpty())

        // Legitimate quickboot right after boot succeeds
        val realBootReceiver = BootReceiver().apply {
            repositoryProvider = { repo }
            schedulerProvider = { scheduler }
            backgroundExecutor = Executor { it.run() }
            elapsedRealtimeProvider = { 15_000L }
        }
        realBootReceiver.onReceive(RuntimeEnvironment.getApplication(), Intent(BootReceiver.ACTION_QUICKBOOT_POWERON))
        assertEquals("Legitimate QUICKBOOT_POWERON within boot window must reschedule", 1, scheduled.size)
    }

    @Test
    fun bootReceiver_onApi35_restoresInterruptedRingingSessionViaInjectedScheduler() {
        val context = RuntimeEnvironment.getApplication()
        AlarmSessionStore.fromContext(context).saveSession(
            PersistedAlarmSession(
                active = true,
                stage = AlarmSessionStore.STAGE_RINGING,
                alarmId = 88,
                label = "ورد الفجر",
                startPage = 5,
                pageCount = 2,
                volumeLevel = 85,
                isVibrate = true,
                soundUri = null,
                wirdSurahNumber = null,
                startAyah = null,
                dailyAyahCount = null
            )
        )

        val snoozed = mutableListOf<Pair<AlarmItem, Long>>()
        val repo = object : AlarmRepository {
            override fun saveAlarm(alarm: AlarmItem) {}
            override fun getAllAlarms(): List<AlarmItem> = emptyList()
            override fun getActiveAlarms(): List<AlarmItem> = emptyList()
            override fun getAlarmById(id: Int): AlarmItem? = null
            override fun deleteAlarm(id: Int) {}
        }
        val scheduler = object : AlarmScheduler {
            override fun schedule(item: AlarmItem) {}
            override fun scheduleSnooze(item: AlarmItem, triggerAtMillis: Long) {
                snoozed.add(item to triggerAtMillis)
            }
            override fun cancel(item: AlarmItem) {}
            override fun cancel(alarmId: Int) {}
        }

        val receiver = BootReceiver().apply {
            repositoryProvider = { repo }
            schedulerProvider = { scheduler }
            sdkIntProvider = { 35 }
        }
        receiver.rescheduleAllAlarms(context, shouldRestoreSession = true)

        assertEquals("Android 15 boot restore must use injected schedulerProvider", 1, snoozed.size)
        assertEquals(88, snoozed.first().first.id)
    }

    @Test
    fun bootReceiver_onApi34_failClosedOnInvalidUidOutsideBootWindow_andRejectsAppUid() {
        val scheduled = mutableListOf<AlarmItem>()
        val repo = object : AlarmRepository {
            private val items = mutableMapOf(
                10 to AlarmItem(id = 10, timeInMillis = System.currentTimeMillis() + 3_600_000L, isEnabled = true)
            )
            override fun saveAlarm(alarm: AlarmItem) { items[alarm.id] = alarm }
            override fun getAllAlarms(): List<AlarmItem> = items.values.toList()
            override fun getActiveAlarms(): List<AlarmItem> = items.values.filter { it.isEnabled }
            override fun getAlarmById(id: Int): AlarmItem? = items[id]
            override fun deleteAlarm(id: Int) { items.remove(id) }
        }
        val scheduler = object : AlarmScheduler {
            override fun schedule(item: AlarmItem) { scheduled.add(item) }
            override fun cancel(item: AlarmItem) {}
            override fun cancel(alarmId: Int) {}
        }

        // Case 1: API 34+ with Process.INVALID_UID (-1) outside boot window MUST be rejected (fail-closed)
        val unsharedSenderAfterBoot = BootReceiver().apply {
            repositoryProvider = { repo }
            schedulerProvider = { scheduler }
            backgroundExecutor = Executor { it.run() }
            sdkIntProvider = { 34 }
            sentFromUidProvider = { Process.INVALID_UID }
            elapsedRealtimeProvider = { BootReceiver.MAX_QUICKBOOT_UPTIME_MS + 60_000L }
        }
        unsharedSenderAfterBoot.onReceive(RuntimeEnvironment.getApplication(), Intent(BootReceiver.ACTION_QUICKBOOT_POWERON))
        assertTrue("API 34+ INVALID_UID after boot window must be rejected", scheduled.isEmpty())

        // Case 2: API 34+ with app UID (>= FIRST_APPLICATION_UID) MUST be rejected even within boot window
        val thirdPartyAppWithinBoot = BootReceiver().apply {
            repositoryProvider = { repo }
            schedulerProvider = { scheduler }
            backgroundExecutor = Executor { it.run() }
            sdkIntProvider = { 34 }
            sentFromUidProvider = { Process.FIRST_APPLICATION_UID + 42 }
            elapsedRealtimeProvider = { 10_000L }
        }
        thirdPartyAppWithinBoot.onReceive(RuntimeEnvironment.getApplication(), Intent(BootReceiver.ACTION_QUICKBOOT_POWERON))
        assertTrue("API 34+ third-party app UID must always be rejected", scheduled.isEmpty())

        // Case 3: API 34+ with verified SYSTEM_UID succeeds
        val systemSender = BootReceiver().apply {
            repositoryProvider = { repo }
            schedulerProvider = { scheduler }
            backgroundExecutor = Executor { it.run() }
            sdkIntProvider = { 34 }
            sentFromUidProvider = { Process.SYSTEM_UID }
            elapsedRealtimeProvider = { BootReceiver.MAX_QUICKBOOT_UPTIME_MS + 60_000L }
        }
        systemSender.onReceive(RuntimeEnvironment.getApplication(), Intent(BootReceiver.ACTION_QUICKBOOT_POWERON))
        assertEquals("API 34+ verified SYSTEM_UID must reschedule", 1, scheduled.size)
    }

    @Test
    fun silenceRinging_fromPreview_doesNotSilenceActiveRealAlarm() {
        val context = RuntimeEnvironment.getApplication()
        val controller = Robolectric.buildService(AlarmForegroundService::class.java).create()
        val service = controller.get()

        service.onStartCommand(
            AlarmAlertIntentFactory.buildStartServiceIntent(
                context = context,
                alarmId = 55,
                label = "ورد الفجر",
                targetPage = 1,
                startPage = 1,
                pageCount = 2,
                volumeLevel = 90,
                isVibrate = false,
                soundUri = null
            ),
            0,
            1
        )
        assertTrue(AlarmForegroundService.isAlarmRingingGlobally)
        assertTrue(AlarmForegroundService.isServiceCurrentlyRinging())

        // Preview silence intent (alarmId = -99) arrives while real alarm 55 is ringing
        val previewSilence = AlarmAlertIntentFactory.buildSilenceServiceIntent(
            context = context,
            alarmId = -99,
            label = "معاينة",
            startPage = 1,
            pageCount = 1
        )
        val result = service.onStartCommand(previewSilence, 0, 2)
        assertEquals(Service.START_STICKY, result)
        assertTrue("Preview silence must NOT clear real alarm ringing flag", AlarmForegroundService.isAlarmRingingGlobally)
        assertTrue("Preview silence must NOT stop real foreground ringing", AlarmForegroundService.isServiceCurrentlyRinging())
        assertFalse("Service must NOT stopSelf when ignoring preview silence", shadowOf(service).isStoppedBySelf)

        controller.destroy()
    }

    @Test
    fun collidingAlarm_onFreshServiceStart_completesDeferralBeforeStopSelf() {
        val context = RuntimeEnvironment.getApplication()
        // Simulate an already-active reading session for alarm 10
        AlarmForegroundService.isReadingSessionActiveGlobally = true
        AlarmForegroundService.activeSessionAlarmId = 10

        val collidingAlarm = AlarmItem(id = 20, timeInMillis = System.currentTimeMillis(), isEnabled = true)
        val stored = mutableMapOf(20 to collidingAlarm)
        val snoozed = mutableListOf<Pair<AlarmItem, Long>>()
        val repo = object : AlarmRepository {
            override fun saveAlarm(alarm: AlarmItem) { stored[alarm.id] = alarm }
            override fun getAllAlarms(): List<AlarmItem> = stored.values.toList()
            override fun getActiveAlarms(): List<AlarmItem> = stored.values.filter { it.isEnabled }
            override fun getAlarmById(id: Int): AlarmItem? = stored[id]
            override fun deleteAlarm(id: Int) { stored.remove(id) }
        }
        val scheduler = object : AlarmScheduler {
            override fun schedule(item: AlarmItem) {}
            override fun scheduleSnooze(item: AlarmItem, triggerAtMillis: Long) { snoozed.add(item to triggerAtMillis) }
            override fun cancel(item: AlarmItem) {}
            override fun cancel(alarmId: Int) {}
        }

        val controller = Robolectric.buildService(AlarmForegroundService::class.java).create()
        val service = controller.get().apply {
            repositoryProvider = { repo }
            schedulerProvider = { scheduler }
            ioDispatcher = Dispatchers.Unconfined
        }

        val collidingIntent = AlarmAlertIntentFactory.buildStartServiceIntent(
            context = context,
            alarmId = 20,
            label = "منبه متصادم",
            targetPage = 2,
            startPage = 2,
            pageCount = 1,
            volumeLevel = 80,
            isVibrate = false,
            soundUri = null
        )
        service.onStartCommand(collidingIntent, 0, 1)
        shadowOf(android.os.Looper.getMainLooper()).idle()

        assertNotNull("Colliding alarm must have snoozeTriggerMillis saved before stopSelf", stored[20]?.snoozeTriggerMillis)
        assertEquals("Colliding alarm must be scheduled for deferred snooze", 1, snoozed.size)
        assertEquals(20, snoozed.first().first.id)
        assertEquals(AlarmForegroundService.NOTIFICATION_ID, shadowOf(service).lastForegroundNotificationId)
        assertTrue("Fresh service must stopSelf after deferral completes", shadowOf(service).isStoppedBySelf)
        controller.destroy()
    }

    @Test
    fun alarmReceiver_clearsOrphanedSession_insteadOfDeferringOtherAlarms() {
        val context = RuntimeEnvironment.getApplication()
        // Persist an orphaned session whose backing alarm (999) was deleted from repository
        AlarmSessionStore.fromContext(context).saveSession(
            PersistedAlarmSession(
                active = true,
                stage = AlarmSessionStore.STAGE_MUSHAF_READING,
                alarmId = 999,
                label = "منبه محذوف",
                startPage = 1,
                pageCount = 1,
                volumeLevel = 80,
                isVibrate = true,
                soundUri = null,
                wirdSurahNumber = null,
                startAyah = null,
                dailyAyahCount = null
            )
        )
        AlarmForegroundService.activeSessionAlarmId = 999
        AlarmForegroundService.isReadingSessionActiveGlobally = true

        val realAlarm = AlarmItem(id = 200, timeInMillis = System.currentTimeMillis(), isEnabled = true, label = "منبه حقيقي")
        val stored = mutableMapOf(200 to realAlarm)
        val snoozed = mutableListOf<Int>()
        val repo = object : AlarmRepository {
            override fun saveAlarm(alarm: AlarmItem) { stored[alarm.id] = alarm }
            override fun getAllAlarms(): List<AlarmItem> = stored.values.toList()
            override fun getActiveAlarms(): List<AlarmItem> = stored.values.filter { it.isEnabled }
            override fun getAlarmById(id: Int): AlarmItem? = stored[id]
            override fun deleteAlarm(id: Int) { stored.remove(id) }
        }
        val scheduler = object : AlarmScheduler {
            override fun schedule(item: AlarmItem) {}
            override fun scheduleSnooze(item: AlarmItem, triggerAtMillis: Long) { snoozed.add(item.id) }
            override fun cancel(item: AlarmItem) {}
            override fun cancel(alarmId: Int) {}
        }

        val receiver = AlarmReceiver().apply {
            repositoryProvider = { repo }
            schedulerProvider = { scheduler }
        }
        val triggerIntent = Intent(AlarmReceiver.ACTION_TRIGGER_ALARM).apply {
            putExtra(AlarmReceiver.EXTRA_ALARM_ID, 200)
            putExtra(AlarmReceiver.EXTRA_ALARM_LABEL, "منبه حقيقي")
        }
        receiver.handleAlarmTrigger(context, triggerIntent)

        assertTrue("Real alarm must NOT be deferred by an orphaned session", snoozed.isEmpty())
        val activeSession = AlarmSessionStore.fromContext(context).loadSession()
        assertNotNull(activeSession)
        assertEquals("Orphaned session must be replaced by firing real alarm", 200, activeSession?.alarmId)
    }

    @Test
    fun restoreSession_withSuppressActivityLaunch_doesNotDoubleLaunchActivity() {
        val context = RuntimeEnvironment.getApplication()
        AlarmSessionStore.fromContext(context).saveSession(
            PersistedAlarmSession(
                active = true,
                stage = AlarmSessionStore.STAGE_MUSHAF_READING,
                alarmId = 60,
                label = "ورد الظهر",
                startPage = 20,
                pageCount = 2,
                volumeLevel = 75,
                isVibrate = false,
                soundUri = null,
                wirdSurahNumber = null,
                startAyah = null,
                dailyAyahCount = null
            )
        )

        val controller = Robolectric.buildService(AlarmForegroundService::class.java).create()
        val service = controller.get()
        val restoreIntent = Intent(context, AlarmForegroundService::class.java).apply {
            action = AlarmForegroundService.ACTION_RESTORE_SESSION
            putExtra(AlarmForegroundService.EXTRA_SUPPRESS_ACTIVITY_LAUNCH, true)
        }
        val result = service.onStartCommand(restoreIntent, 0, 1)

        assertEquals(Service.START_STICKY, result)
        assertTrue(AlarmForegroundService.isServiceRunning())
        assertNull("Activity must not be double-launched when EXTRA_SUPPRESS_ACTIVITY_LAUNCH is true", shadowOf(service).nextStartedActivity)
        controller.destroy()
    }
}
