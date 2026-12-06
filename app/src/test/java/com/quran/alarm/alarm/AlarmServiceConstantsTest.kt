package com.quran.alarm.alarm

import com.quran.alarm.alarm.receiver.AlarmReceiver
import com.quran.alarm.alarm.service.AlarmForegroundService
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class AlarmServiceConstantsTest {

    @Test
    fun verifyActionConstants() {
        assertEquals("com.quran.alarm.ACTION_START_ALARM", AlarmForegroundService.ACTION_START_ALARM)
        assertEquals("com.quran.alarm.ACTION_STOP_ALARM", AlarmForegroundService.ACTION_STOP_ALARM)
        assertEquals("com.quran.alarm.ACTION_SILENCE_RINGING", AlarmForegroundService.ACTION_SILENCE_RINGING)
        assertEquals("com.quran.alarm.ACTION_ALERT_VISIBLE", AlarmForegroundService.ACTION_ALERT_VISIBLE)
        assertEquals("com.quran.alarm.ACTION_TRIGGER_ALARM", AlarmReceiver.ACTION_TRIGGER_ALARM)
        assertEquals("com.quran.alarm.EXTRA_SOUND_URI", AlarmForegroundService.EXTRA_SOUND_URI)
        assertEquals("com.quran.alarm.EXTRA_SOUND_URI", AlarmReceiver.EXTRA_SOUND_URI)
    }

    @Test
    fun verifyNotificationChannelMetadata() {
        assertEquals("quran_alarm_channel", AlarmForegroundService.CHANNEL_ID)
        assertEquals("منبه القرآن الكريم", AlarmForegroundService.CHANNEL_NAME)
        assertEquals("quran_alarm_ongoing_channel", AlarmForegroundService.CHANNEL_ONGOING_ID)
        assertEquals("حالة المنبه النشط", AlarmForegroundService.CHANNEL_ONGOING_NAME)
        assertEquals(1001, AlarmForegroundService.NOTIFICATION_ID)
    }

    @Test
    fun verifyServiceDeclaredInManifest() {
        val manifestFile = listOf(
            File("src/main/AndroidManifest.xml"),
            File("app/src/main/AndroidManifest.xml")
        ).firstOrNull { it.exists() }
        assertNotNull("AndroidManifest.xml must exist for verification", manifestFile)
        val content = manifestFile!!.readText()
        assertTrue(
            "AlarmForegroundService must be declared in AndroidManifest",
            content.contains("AlarmForegroundService")
        )
        assertTrue(
            "foregroundServiceType must be mediaPlayback",
            content.contains("mediaPlayback")
        )
        val normalized = content.replace("\r\n", "\n")
        assertTrue(
            "TimeAndPackageChangeReceiver must not be exported to third-party apps",
            normalized.contains("TimeAndPackageChangeReceiver\"\n            android:directBootAware=\"true\"\n            android:exported=\"false\"")
        )
    }
}

