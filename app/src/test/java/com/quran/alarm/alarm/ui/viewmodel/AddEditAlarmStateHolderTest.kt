package com.quran.alarm.alarm.ui.viewmodel

import com.quran.alarm.alarm.domain.model.AlarmItem
import com.quran.alarm.alarm.domain.model.AlarmSoundPresets
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AddEditAlarmStateHolderTest {

    @Test
    fun editingWrappedSequentialAlarm_preservesPageCountWhenTimeChanged() {
        val wrapped = AlarmItem(
            id = 44,
            hour = 5,
            minute = 0,
            repeatDays = setOf(1, 2, 3, 4, 5, 6, 7),
            isEnabled = true,
            targetPage = 602,
            startPage = 602,
            pageCount = 5,
            isSequential = true
        )
        val holder = AddEditAlarmStateHolder(alarmToEdit = wrapped, existingAlarmIds = setOf(44))

        assertEquals(5, holder.preservedWrappedPageCount)
        assertEquals(5, holder.calculatedPageCount)
        assertEquals(2, holder.effectiveEndPage)
        assertFalse(holder.isCurrentRangeInverted)

        holder.hour12 = 6
        holder.minute = 20
        holder.isAm = true
        holder.label = "تعديل الوقت"

        val built = holder.buildAlarmItem()
        assertNotNull(built)
        assertEquals(602, built!!.startPage)
        assertEquals(5, built.pageCount)
        assertEquals(6, built.hour)
        assertEquals(20, built.minute)
        assertNull("explicitTriggerMillis must be delegated to AlarmViewModel.saveAlarm", built.explicitTriggerMillis)

        // Modifying the wird range clears wrapped preservation
        holder.selectStartPage(15)
        assertNull(holder.preservedWrappedPageCount)
    }

    @Test
    fun labelPresetsAndPreviewPayload_reflectSelectedWird() {
        val holder = AddEditAlarmStateHolder()
        holder.selectStartPage(293)
        holder.selectEndPage(304)
        holder.volumeLevel = 70f
        holder.isVibrate = false
        holder.selectedSoundUri = AlarmSoundPresets.URI_ADHAN_FAJR

        val preview = holder.buildPreviewPayload()
        assertEquals(293, preview.startPage)
        assertEquals(12, preview.pageCount)
        assertEquals(70, preview.volumeLevel)
        assertFalse(preview.isVibrate)
        assertEquals(AlarmSoundPresets.URI_ADHAN_FAJR, preview.soundUri)

        val kahfPreset = AlarmLabelPreset.ALL_PRESETS.first { it.fixedSurahNumber == 18 }
        holder.applyLabelPreset(kahfPreset)
        assertEquals(18, holder.selectedStartSurah)
        assertEquals(18, holder.selectedEndSurah)
        assertEquals(293, holder.startPage)
        assertEquals(304, holder.endPage)
        assertFalse(holder.isSequential)
        assertTrue(holder.label.contains("الكهف"))
    }
}
