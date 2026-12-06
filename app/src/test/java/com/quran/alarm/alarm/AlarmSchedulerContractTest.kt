package com.quran.alarm.alarm

import android.app.AlarmManager
import android.content.Context
import com.quran.alarm.alarm.data.scheduler.AlarmSchedulerImpl
import com.quran.alarm.alarm.domain.model.AlarmItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowAlarmManager

/**
 * Real contract test for [AlarmSchedulerImpl] executing on Robolectric.
 * Verifies interaction with Android [AlarmManager], [AlarmManager.AlarmClockInfo], and Intent packaging.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AlarmSchedulerContractTest {

    private lateinit var context: Context
    private lateinit var alarmManager: AlarmManager
    private lateinit var shadowAlarmManager: ShadowAlarmManager
    private lateinit var scheduler: AlarmSchedulerImpl

    @Before
    fun setUp() {
        context = RuntimeEnvironment.getApplication()
        alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        shadowAlarmManager = Shadows.shadowOf(alarmManager)
        ShadowAlarmManager.setCanScheduleExactAlarms(true)
        scheduler = AlarmSchedulerImpl(context, alarmManager)
    }

    @Test
    fun schedule_setsAlarmClock_withExactTimeAndPendingIntent() {
        val alarm = AlarmItem(id = 10, hour = 5, minute = 30, isEnabled = true)
        scheduler.schedule(alarm)

        val scheduled = shadowAlarmManager.nextScheduledAlarm
        assertNotNull("Alarm must be scheduled in AlarmManager", scheduled)
        assertEquals(alarm.getNextTriggerMillis(), scheduled?.triggerAtTime)
        assertNotNull("AlarmClockInfo must be present on scheduled alarm", scheduled?.alarmClockInfo)
        assertNotNull("Operation PendingIntent must be present", scheduled?.operation)
    }

    @Test
    fun schedule_cancelsAlarm_whenDisabled() {
        val activeAlarm = AlarmItem(id = 11, hour = 6, minute = 0, isEnabled = true)
        scheduler.schedule(activeAlarm)
        assertNotNull(shadowAlarmManager.nextScheduledAlarm)

        val disabledAlarm = activeAlarm.copy(isEnabled = false)
        scheduler.schedule(disabledAlarm)

        val scheduled = shadowAlarmManager.nextScheduledAlarm
        assertNull("Disabled alarm must not be scheduled", scheduled)
    }

    @Test
    fun cancel_byItem_cancelsAlarmClockInAlarmManager() {
        val alarm = AlarmItem(id = 12, hour = 7, minute = 15, isEnabled = true)
        scheduler.schedule(alarm)
        assertNotNull(shadowAlarmManager.nextScheduledAlarm)

        scheduler.cancel(alarm)
        val scheduled = shadowAlarmManager.nextScheduledAlarm
        assertNull("Alarm must be removed from AlarmManager after cancel(item)", scheduled)
    }

    @Test
    fun cancel_byId_cancelsAlarmClockInAlarmManager() {
        val alarm = AlarmItem(id = 13, hour = 8, minute = 45, isEnabled = true)
        scheduler.schedule(alarm)
        assertNotNull(shadowAlarmManager.nextScheduledAlarm)

        scheduler.cancel(alarm.id)
        val scheduled = shadowAlarmManager.nextScheduledAlarm
        assertNull("Alarm must be removed from AlarmManager after cancel(alarmId)", scheduled)
    }

    @Test
    fun createOperationIntent_containsAllWirdAndVolumeExtras() {
        val alarm = AlarmItem(
            id = 14,
            hour = 5,
            minute = 0,
            label = "صلاة الفجر والورد القرآني",
            startPage = 77,
            pageCount = 10,
            volumeLevel = 85,
            isVibrationEnabled = true,
            soundUri = "preset://adhan_fajr",
            wirdSurahNumber = 2,
            startAyah = 10,
            dailyAyahCount = 5
        )

        val pendingIntent = scheduler.createOperationIntent(alarm)
        assertNotNull("Operation PendingIntent must not be null", pendingIntent)

        val savedIntent = Shadows.shadowOf(pendingIntent).savedIntent
        assertNotNull("Saved broadcast Intent must not be null", savedIntent)
        assertEquals(com.quran.alarm.alarm.receiver.AlarmReceiver.ACTION_TRIGGER_ALARM, savedIntent.action)
        assertEquals(14, savedIntent.getIntExtra(com.quran.alarm.alarm.receiver.AlarmReceiver.EXTRA_ALARM_ID, -1))
        assertEquals("صلاة الفجر والورد القرآني", savedIntent.getStringExtra(com.quran.alarm.alarm.receiver.AlarmReceiver.EXTRA_ALARM_LABEL))
        assertEquals(77, savedIntent.getIntExtra(com.quran.alarm.alarm.receiver.AlarmReceiver.EXTRA_START_PAGE, -1))
        assertEquals(10, savedIntent.getIntExtra(com.quran.alarm.alarm.receiver.AlarmReceiver.EXTRA_PAGE_COUNT, -1))
        assertEquals(85, savedIntent.getIntExtra(com.quran.alarm.alarm.receiver.AlarmReceiver.EXTRA_VOLUME_LEVEL, -1))
        assertEquals(true, savedIntent.getBooleanExtra(com.quran.alarm.alarm.receiver.AlarmReceiver.EXTRA_IS_VIBRATE, false))
        assertEquals("preset://adhan_fajr", savedIntent.getStringExtra(com.quran.alarm.alarm.receiver.AlarmReceiver.EXTRA_SOUND_URI))
        assertEquals(false, savedIntent.getBooleanExtra(com.quran.alarm.alarm.receiver.AlarmReceiver.EXTRA_IS_SNOOZE_TRIGGER, true))
        assertEquals(2, savedIntent.getIntExtra(com.quran.alarm.alarm.service.AlarmAlertIntentFactory.EXTRA_WIRD_SURAH_NUMBER, -1))
        assertEquals(10, savedIntent.getIntExtra(com.quran.alarm.alarm.service.AlarmAlertIntentFactory.EXTRA_START_AYAH, -1))
        assertEquals(5, savedIntent.getIntExtra(com.quran.alarm.alarm.service.AlarmAlertIntentFactory.EXTRA_DAILY_AYAH_COUNT, -1))

        val showIntent = scheduler.createShowIntent(alarm)
        assertNotNull("Show PendingIntent for AlarmClockInfo must not be null", showIntent)
        val savedShowIntent = Shadows.shadowOf(showIntent).savedIntent
        assertEquals(14, savedShowIntent.getIntExtra(com.quran.alarm.alarm.receiver.AlarmReceiver.EXTRA_ALARM_ID, -1))
    }

    @Test
    fun schedule_withClearedSnooze_cancelsPreviousSnoozePendingIntent() {
        val alarm = AlarmItem(id = 17, hour = 5, minute = 0, isEnabled = true)
        val snoozeTime = System.currentTimeMillis() + 300_000L
        scheduler.scheduleSnooze(alarm, snoozeTime)
        assertEquals(1, shadowAlarmManager.scheduledAlarms.size)

        // Rescheduling primary alarm with snoozeTriggerMillis = null must cancel the old snooze alarm
        scheduler.schedule(alarm.copy(snoozeTriggerMillis = null))
        assertEquals(1, shadowAlarmManager.scheduledAlarms.size)
        assertEquals(alarm.getNextTriggerMillis(), shadowAlarmManager.nextScheduledAlarm?.triggerAtTime)
    }

    @Test
    fun scheduleSnooze_schedulesOnIsolatedRequestCode_andCancelClearsIt() {
        val alarm = AlarmItem(id = 15, hour = 5, minute = 0, isEnabled = true)
        val snoozeTime = System.currentTimeMillis() + 300_000L
        scheduler.scheduleSnooze(alarm, snoozeTime)

        val scheduled = shadowAlarmManager.nextScheduledAlarm
        assertNotNull("Snooze alarm must be scheduled", scheduled)
        assertEquals(snoozeTime, scheduled?.triggerAtTime)

        scheduler.cancel(alarm.id)
        assertNull("Cancel must remove snooze alarm as well", shadowAlarmManager.nextScheduledAlarm)
    }

    @Test
    fun schedule_whenExactAlarmPermissionRevoked_fallsBackWithoutCrashing() {
        org.robolectric.shadows.ShadowAlarmManager.setCanScheduleExactAlarms(false)
        try {
            val alarm = AlarmItem(id = 16, hour = 5, minute = 15, isEnabled = true)
            scheduler.schedule(alarm)

            val scheduled = shadowAlarmManager.nextScheduledAlarm
            assertNotNull("Fallback alarm must still be scheduled via setAndAllowWhileIdle", scheduled)
            assertEquals(alarm.getNextTriggerMillis(), scheduled?.triggerAtTime)
        } finally {
            org.robolectric.shadows.ShadowAlarmManager.setCanScheduleExactAlarms(true)
        }
    }
}
