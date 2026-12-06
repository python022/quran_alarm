package com.quran.alarm.alarm

import android.content.Context
import android.media.AudioManager
import android.os.Vibrator
import com.quran.alarm.alarm.audio.AlarmVibratorManager
import com.quran.alarm.alarm.audio.VolumeEnforcer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class VibrationAndAudioEnforcerTest {

    @Test
    fun vibratorManager_startAndStopVibration_updatesState() {
        val manager = AlarmVibratorManager(context = RuntimeEnvironment.getApplication())
        assertFalse(manager.isVibrating)
        manager.startVibration()
        assertTrue(manager.isVibrating)
        manager.stopVibration()
        assertFalse(manager.isVibrating)
    }

    @Test
    fun volumeEnforcer_initialStateIsNotEnforcing() {
        val enforcer = VolumeEnforcer(context = RuntimeEnvironment.getApplication())
        assertFalse(enforcer.isEnforcing)
    }

    @Test
    fun volumeEnforcer_enforcesConfiguredVolumeBothUpAndDown_andRestoresOnStop() {
        val context = RuntimeEnvironment.getApplication()
        val sysAudio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val maxVol = sysAudio.getStreamMaxVolume(AudioManager.STREAM_ALARM)

        // Case 1: System volume is at max (100%), user configured 20% -> must LOWER stream volume
        sysAudio.setStreamVolume(AudioManager.STREAM_ALARM, maxVol, 0)
        val lowerEnforcer = VolumeEnforcer(context)
        lowerEnforcer.startEnforcing(volumePercent = 20)
        val expectedLow = ((maxVol * 20 + 99) / 100).coerceIn(1, maxVol)
        assertEquals(expectedLow, sysAudio.getStreamVolume(AudioManager.STREAM_ALARM))
        lowerEnforcer.stopEnforcing()
        assertEquals(maxVol, sysAudio.getStreamVolume(AudioManager.STREAM_ALARM))

        // Case 2: System volume is low (1), user configured 100% -> must RAISE and lock volume
        sysAudio.setStreamVolume(AudioManager.STREAM_ALARM, 1, 0)
        val raiseEnforcer = VolumeEnforcer(context)
        raiseEnforcer.startEnforcing(volumePercent = 100)
        assertEquals(maxVol, sysAudio.getStreamVolume(AudioManager.STREAM_ALARM))

        // Simulate user pressing volume down -> enforceTargetVolume restores it
        sysAudio.setStreamVolume(AudioManager.STREAM_ALARM, 1, 0)
        raiseEnforcer.enforceTargetVolume()
        assertEquals(maxVol, sysAudio.getStreamVolume(AudioManager.STREAM_ALARM))

        raiseEnforcer.stopEnforcing()
        assertEquals(1, sysAudio.getStreamVolume(AudioManager.STREAM_ALARM))
    }

    @Test
    fun volumeEnforcer_clampsInvalidVolumePercentages() {
        val enforcer = VolumeEnforcer(context = RuntimeEnvironment.getApplication())
        enforcer.startEnforcing(volumePercent = -10)
        assertEquals(1, enforcer.targetVolumePercent)

        enforcer.startEnforcing(volumePercent = 250)
        assertEquals(100, enforcer.targetVolumePercent)
        enforcer.stopEnforcing()
    }

    @Test
    fun verifyVibratePermissionDeclaredInManifest() {
        val manifestFile = listOf(
            File("src/main/AndroidManifest.xml"),
            File("app/src/main/AndroidManifest.xml")
        ).firstOrNull { it.exists() }
            ?: error("AndroidManifest.xml must exist")
        val content = manifestFile.readText()
        assertTrue("android.permission.VIBRATE must be declared in AndroidManifest.xml", content.contains("android.permission.VIBRATE"))
    }
}

