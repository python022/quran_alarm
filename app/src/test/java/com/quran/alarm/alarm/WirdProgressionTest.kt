package com.quran.alarm.alarm

import com.quran.alarm.alarm.domain.model.AlarmItem
import com.quran.alarm.alarm.domain.model.DailyAlarmTime
import com.quran.alarm.alarm.domain.model.DailySchedulePreset
import com.quran.alarm.alarm.domain.model.QuranStructure
import com.quran.alarm.alarm.domain.model.WirdSelectionMode
import com.quran.alarm.alarm.ui.viewmodel.AddEditAlarmStateHolder
import java.util.Calendar
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WirdProgressionTest {

    @Test
    fun standardWird_calculatesEndPageCorrectly() {
        val alarm = AlarmItem(
            id = 1,
            hour = 5,
            minute = 0,
            startPage = 42,
            pageCount = 5
        )

        assertEquals(42, alarm.startPage)
        assertEquals(46, alarm.endPage) // 42, 43, 44, 45, 46
    }

    @Test
    fun advanceToNextWird_advancesByPageCount_whenSequential() {
        val day1Alarm = AlarmItem(
            id = 1,
            hour = 5,
            minute = 0,
            startPage = 42,
            pageCount = 5,
            isSequential = true
        )

        val day2Alarm = day1Alarm.advanceToNextWird()
        assertEquals(47, day2Alarm.startPage)
        assertEquals(51, day2Alarm.endPage)

        val day3Alarm = day2Alarm.advanceToNextWird()
        assertEquals(52, day3Alarm.startPage)
        assertEquals(56, day3Alarm.endPage)
    }

    @Test
    fun advanceToNextWird_doesNotAdvance_whenFixedWird_andClearsSnooze() {
        // e.g. Surat Al-Mulk daily (page 562 to 564)
        val fixedAlarm = AlarmItem(
            id = 10,
            hour = 22,
            minute = 30,
            startPage = 562,
            pageCount = 3,
            isSequential = false,
            explicitTriggerMillis = 1_700_000_000_000L,
            snoozeTriggerMillis = 1_700_000_300_000L
        )

        val nextAlarm = fixedAlarm.advanceToNextWird()
        assertEquals(562, nextAlarm.startPage)
        assertEquals(564, nextAlarm.endPage)
        assertNull("Completing fixed wird must clear stale snoozeTriggerMillis", nextAlarm.snoozeTriggerMillis)
        assertNull("Completing fixed wird must clear stale explicitTriggerMillis", nextAlarm.explicitTriggerMillis)
    }

    @Test
    fun advanceToNextWird_wrapsAroundAtPage604() {
        val alarm = AlarmItem(
            id = 2,
            hour = 5,
            minute = 0,
            startPage = 601,
            pageCount = 5,
            isSequential = true
        )

        val nextAlarm = alarm.advanceToNextWird()
        assertEquals(2, nextAlarm.startPage)
    }

    @Test
    fun quranStructure_surahsMetadata_isCompleteAndAccurate() {
        assertEquals(114, QuranStructure.SURAHS.size)
        
        // Surah 1: Al-Fatihah
        val fatihah = QuranStructure.getSurahByNumber(1)
        assertEquals("الفاتحة", fatihah.nameArabic)
        assertEquals(1, fatihah.startPage)
        assertEquals(1, fatihah.endPage)
        assertEquals(7, fatihah.ayahCount)

        // Surah 2: Al-Baqarah
        val baqarah = QuranStructure.getSurahByNumber(2)
        assertEquals("البقرة", baqarah.nameArabic)
        assertEquals(2, baqarah.startPage)
        assertEquals(49, baqarah.endPage)
        assertEquals(286, baqarah.ayahCount)

        // Surah 18: Al-Kahf
        val kahf = QuranStructure.getSurahByNumber(18)
        assertEquals("الكهف", kahf.nameArabic)
        assertEquals(293, kahf.startPage)
        assertEquals(304, kahf.endPage)

        // Surah 67: Al-Mulk
        val mulk = QuranStructure.getSurahByNumber(67)
        assertEquals("الملك", mulk.nameArabic)
        assertEquals(562, mulk.startPage)
        assertEquals(564, mulk.endPage)

        // Surah 114: An-Nas
        val nas = QuranStructure.getSurahByNumber(114)
        assertEquals("الناس", nas.nameArabic)
        assertEquals(604, nas.startPage)
        assertEquals(604, nas.endPage)
    }

    @Test
    fun quranStructure_ahzabMetadata_isCompleteAndAccurate() {
        assertEquals(60, QuranStructure.HIZB_START_PAGES.size)
        assertEquals(1, QuranStructure.getStartPageForHizb(1))
        assertEquals(10, QuranStructure.getEndPageForHizb(1))
        assertEquals(11, QuranStructure.getStartPageForHizb(2))
        assertEquals(591, QuranStructure.getStartPageForHizb(60))
        assertEquals(604, QuranStructure.getEndPageForHizb(60))
    }

    @Test
    fun quranStructure_pageMapping_resolvesAccurately() {
        assertEquals("البقرة", QuranStructure.getSurahAtPage(2).nameArabic)
        assertEquals("الكهف", QuranStructure.getSurahAtPage(295).nameArabic)
        assertEquals("الإخلاص", QuranStructure.getSurahAtPage(604).nameArabic)
        assertEquals("العصر", QuranStructure.getSurahAtPage(601).nameArabic)

        val surahsOn604 = QuranStructure.getSurahsAtPage(604)
        assertEquals(3, surahsOn604.size)
        assertEquals(listOf("الإخلاص", "الفلق", "الناس"), surahsOn604.map { it.nameArabic })

        val surahsOn601 = QuranStructure.getSurahsAtPage(601)
        assertEquals(3, surahsOn601.size)
        assertEquals(listOf("العصر", "الهمزة", "الفيل"), surahsOn601.map { it.nameArabic })

        assertEquals(1, QuranStructure.getJuzAtPage(1))
        assertEquals(3, QuranStructure.getJuzAtPage(42))
        assertEquals(30, QuranStructure.getJuzAtPage(604))

        assertEquals(1, QuranStructure.getHizbAtPage(1))
        assertEquals(5, QuranStructure.getHizbAtPage(42))
        assertEquals(60, QuranStructure.getHizbAtPage(604))
    }

    @Test
    fun stateHolder_selectingStartSurahPastEndSurah_autoPushesEndSurahAndCalculatesPages() {
        val holder = AddEditAlarmStateHolder(alarmToEdit = null, existingAlarmIds = emptySet())
        holder.selectionMode = WirdSelectionMode.SURAHS
        holder.selectStartSurah(2)
        holder.selectEndSurah(2)

        // User advances start surah past end surah to Surah An-Nisa (4)
        holder.selectStartSurah(4)

        assertTrue(holder.selectedStartSurah <= holder.selectedEndSurah)
        assertEquals(4, holder.selectedEndSurah)
        assertTrue(holder.startPage <= holder.effectiveEndPage)
        assertEquals(30, holder.calculatedPageCount)
    }

    @Test
    fun khatmaForecast_calculatesAccurately() {
        // 5 pages daily starting at page 1
        val forecast1 = QuranStructure.calculateKhatmaForecast(startPage = 1, dailyPages = 5)
        assertEquals(604, forecast1.totalPagesRemaining)
        assertEquals(121, forecast1.daysToComplete) // ceil(604 / 5) = 121
        assertEquals(0f, forecast1.progressPercentage, 0.01f)

        // Halfway through: page 303 (remaining 302 pages) at 10 pages daily
        val forecast2 = QuranStructure.calculateKhatmaForecast(startPage = 303, dailyPages = 10)
        assertEquals(302, forecast2.totalPagesRemaining)
        assertEquals(31, forecast2.daysToComplete) // ceil(302 / 10) = 31
        assertEquals(50f, forecast2.progressPercentage, 0.1f)

        val surahStart = QuranStructure.calculateSurahWirdForecast(surahNumber = 67, startAyah = 1, dailyAyahs = 5)
        assertEquals(0f, surahStart.progressPercentage, 0.01f)

        val surahEnd = QuranStructure.calculateSurahWirdForecast(surahNumber = 67, startAyah = 30, dailyAyahs = 5)
        assertEquals(100f, surahEnd.progressPercentage, 0.01f)
    }

    @Test
    fun singleSurahAyahMode_advancesAndWrapsWithinSurah() {
        // Surah Al-Mulk (67) has 30 ayahs; 10 ayahs daily starting from ayah 1
        val day1 = AlarmItem(
            id = 50,
            hour = 22,
            minute = 0,
            startPage = 562,
            pageCount = 1,
            isSequential = true,
            wirdSurahNumber = 67,
            startAyah = 1,
            dailyAyahCount = 10
        )
        assertTrue(day1.isAyahMode)
        assertEquals(10, day1.endAyah)

        val day2 = day1.advanceToNextWird()
        assertEquals(11, day2.startAyah)
        assertEquals(20, day2.endAyah)

        val day3 = day2.advanceToNextWird()
        assertEquals(21, day3.startAyah)
        assertEquals(30, day3.endAyah)

        // After finishing ayah 30, wraps back to ayah 1 of Surah 67
        val day4 = day3.advanceToNextWird()
        assertEquals(1, day4.startAyah)
        assertEquals(10, day4.endAyah)
    }

    @Test
    fun singleSurahAyahMode_clampsFinalChunkAndFixedModeDoesNotAdvance() {
        // Surah Al-Mulk (67, 30 ayahs): starting at ayah 25 with 10 daily -> ends at 30
        val nearEnd = AlarmItem(
            id = 51,
            hour = 22,
            minute = 0,
            startPage = 564,
            pageCount = 1,
            isSequential = true,
            wirdSurahNumber = 67,
            startAyah = 25,
            dailyAyahCount = 10
        )
        assertEquals(30, nearEnd.endAyah)
        assertEquals(1, nearEnd.advanceToNextWird().startAyah)

        val fixedAyah = nearEnd.copy(isSequential = false)
        assertEquals(25, fixedAyah.advanceToNextWird().startAyah)
    }

    @Test
    fun sameDayPrayerAlarmGroup_triggersChronologicallyAndAdvancesWirdAcrossPrayers() {
        var groupAlarm = AlarmItem(
            id = 70,
            hour = 5,
            minute = 0,
            repeatDays = (Calendar.SUNDAY..Calendar.SATURDAY).toSet(),
            label = "ورد الصلوات الخمس",
            startPage = 1,
            pageCount = 4,
            isSequential = true,
            dailyTimes = DailySchedulePreset.FIVE_PRAYERS.slots
        )
        assertTrue(groupAlarm.isMultiTimeGroup)
        assertEquals(5, groupAlarm.activeDailySessionsCount)

        fun dayMillis(dayOfMonth: Int, hour: Int, minute: Int, second: Int = 0): Long =
            Calendar.getInstance().apply {
                set(2026, Calendar.JUNE, dayOfMonth, hour, minute, second)
                set(Calendar.MILLISECOND, 0)
            }.timeInMillis

        // 04:30 -> next is Fajr 05:00 on pages 1..4
        val t1 = groupAlarm.getNextTriggerMillis(dayMillis(15, 4, 30))
        assertEquals(dayMillis(15, 5, 0), t1)
        assertEquals("ورد الصلوات الخمس • الفجر", groupAlarm.displayLabelMatchingTime(t1))
        assertEquals(1, groupAlarm.startPage)
        assertEquals(4, groupAlarm.endPage)

        // Complete Fajr -> Dhuhr 12:15 on pages 5..8
        groupAlarm = groupAlarm.advanceToNextWird()
        val t2 = groupAlarm.getNextTriggerMillis(dayMillis(15, 5, 10))
        assertEquals(dayMillis(15, 12, 15), t2)
        assertEquals("ورد الصلوات الخمس • الظهر", groupAlarm.displayLabelMatchingTime(t2))
        assertEquals(5, groupAlarm.startPage)
        assertEquals(8, groupAlarm.endPage)

        // Complete Dhuhr -> Asr 15:30 on pages 9..12
        groupAlarm = groupAlarm.advanceToNextWird()
        val t3 = groupAlarm.getNextTriggerMillis(dayMillis(15, 12, 30))
        assertEquals(dayMillis(15, 15, 30), t3)
        assertEquals("ورد الصلوات الخمس • العصر", groupAlarm.displayLabelMatchingTime(t3))
        assertEquals(9, groupAlarm.startPage)
        assertEquals(12, groupAlarm.endPage)

        // Complete Asr -> Maghrib 18:00 on pages 13..16
        groupAlarm = groupAlarm.advanceToNextWird()
        val t4 = groupAlarm.getNextTriggerMillis(dayMillis(15, 16, 0))
        assertEquals(dayMillis(15, 18, 0), t4)
        assertEquals(13, groupAlarm.startPage)

        // Complete Maghrib -> Isha 19:30 on pages 17..20
        groupAlarm = groupAlarm.advanceToNextWird()
        val t5 = groupAlarm.getNextTriggerMillis(dayMillis(15, 18, 15))
        assertEquals(dayMillis(15, 19, 30), t5)
        assertEquals(17, groupAlarm.startPage)
        assertEquals(20, groupAlarm.endPage)

        // Complete Isha -> rolls over to tomorrow Fajr 05:00 on pages 21..24
        groupAlarm = groupAlarm.advanceToNextWird()
        val tomorrowFajr = groupAlarm.getNextTriggerMillis(dayMillis(15, 20, 0))
        assertEquals(dayMillis(16, 5, 0), tomorrowFajr)
        assertEquals(21, groupAlarm.startPage)
        assertEquals(24, groupAlarm.endPage)
    }

    @Test
    fun oneShotMultiTimeGroup_tracksRemainingSameDaySlotsAndStateHolderGuardsLastSlot() {
        val slots = listOf(
            DailyAlarmTime(9, 0, true, "الصباح"),
            DailyAlarmTime(14, 0, true, "الظهر"),
            DailyAlarmTime(20, 0, false, "المساء")
        )
        val oneShotGroup = AlarmItem(
            id = 71,
            hour = 9,
            minute = 0,
            repeatDays = emptySet(),
            dailyTimes = slots,
            explicitTriggerMillis = Calendar.getInstance().apply {
                set(2026, Calendar.JUNE, 15, 9, 0, 0)
                set(Calendar.MILLISECOND, 0)
            }.timeInMillis
        )
        assertEquals(2, oneShotGroup.activeDailySessionsCount)

        val at0905 = Calendar.getInstance().apply {
            set(2026, Calendar.JUNE, 15, 9, 5, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val expected1400 = Calendar.getInstance().apply {
            set(2026, Calendar.JUNE, 15, 14, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        assertFalse("Group must not be expired while 14:00 is still ahead today", oneShotGroup.isOneShotExpired(at0905))
        assertEquals(expected1400, oneShotGroup.getNextSameDayOneShotTriggerMillis(at0905))

        val at1500 = Calendar.getInstance().apply {
            set(2026, Calendar.JUNE, 15, 15, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        assertNull("Disabled 20:00 slot must be skipped", oneShotGroup.getNextSameDayOneShotTriggerMillis(at1500))
        assertTrue("Group must expire once all enabled same-day slots have elapsed", oneShotGroup.isOneShotExpired(at1500))

        val holder = AddEditAlarmStateHolder()
        holder.applyDailySchedulePreset(DailySchedulePreset.MORNING_EVENING)
        assertEquals(2, holder.dailySlots.size)
        assertTrue(holder.toggleDailySlotEnabled(0))
        assertFalse("Last enabled slot cannot be turned off", holder.toggleDailySlotEnabled(1))
    }
}
