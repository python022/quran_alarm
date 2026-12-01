package com.quran.alarm.ui

import com.quran.alarm.alarm.domain.model.AlarmItem
import com.quran.alarm.alarm.domain.model.AlarmSoundPresets
import com.quran.alarm.alarm.domain.model.QuranStructure
import java.util.Calendar
import java.util.Locale
import kotlin.math.ceil

data class WirdSelectionSummary(
    val rangeText: String,
    val livePreviewHeadline: String,
    val livePreviewSubline: String,
    val forecastSummary: String,
    val estimatedTime: String,
    val pageCount: Int
) {
    val isVeryLarge: Boolean get() = pageCount > 20
    val isModeratelyLarge: Boolean get() = pageCount in 11..20
}

/**
 * Pure formatters for Alarm UI presentation in Arabic.
 */
object AlarmUiFormatters {

    /**
     * Converts Eastern Arabic (`٠-٩`) and Extended Arabic-Indic (`۰-۹`) numerals to ASCII `0-9`.
     */
    fun normalizeDigitsToAscii(input: String): String {
        val sb = StringBuilder(input.length)
        for (ch in input) {
            when (ch) {
                in '\u0660'..'\u0669' -> sb.append(('0'.code + (ch.code - 0x0660)).toChar())
                in '\u06F0'..'\u06F9' -> sb.append(('0'.code + (ch.code - 0x06F0)).toChar())
                else -> sb.append(ch)
            }
        }
        return sb.toString()
    }

    fun getHour12(hour24: Int): Int {
        return when (hour24 % 24) {
            0 -> 12
            in 1..12 -> hour24
            else -> hour24 - 12
        }
    }

    fun isAm(hour24: Int): Boolean {
        return (hour24 % 24) < 12
    }

    fun toHour24(hour12: Int, isAm: Boolean): Int {
        val h = hour12.coerceIn(1, 12)
        return when {
            isAm && h == 12 -> 0
            isAm -> h
            !isAm && h == 12 -> 12
            else -> h + 12
        }
    }

    fun formatTime12Hour(hour: Int, minute: Int): String {
        val hour12 = getHour12(hour)
        val minuteFormatted = String.format(Locale.US, "%02d", minute)
        val period = if (isAm(hour)) "ص" else "م"
        return "$hour12:$minuteFormatted $period"
    }

    fun formatDigits12HourPadded(hour24: Int, minute: Int): String {
        val hour12 = getHour12(hour24)
        return String.format(Locale.US, "%02d:%02d", hour12, minute)
    }

    fun getPeriodLabel(hour24: Int): String {
        return if (isAm(hour24)) "ص" else "م"
    }

    fun formatCompactSoundTitle(rawTitle: String?): String {
        val trimmed = rawTitle?.trim()
        if (trimmed.isNullOrEmpty() || trimmed == "نغمة المنبه الافتراضية") {
            return "النغمة الافتراضية"
        }
        return trimmed
    }

    fun formatHoursCount(hours: Int, genitive: Boolean = true): String {
        return when {
            hours == 1 -> "ساعة واحدة"
            hours == 2 -> if (genitive) "ساعتين" else "ساعتان"
            hours in 3..10 -> "$hours ساعات"
            else -> "$hours ساعة"
        }
    }

    fun formatMinutesCount(minutes: Int, genitive: Boolean = true): String {
        return when {
            minutes == 1 -> "دقيقة واحدة"
            minutes == 2 -> if (genitive) "دقيقتين" else "دقيقتان"
            minutes in 3..10 -> "$minutes دقائق"
            else -> "$minutes دقيقة"
        }
    }

    fun formatDaysCount(days: Int, genitive: Boolean = true): String {
        return when {
            days == 1 -> "يوم واحد"
            days == 2 -> if (genitive) "يومين" else "يومان"
            days in 3..10 -> "$days أيام"
            days % 100 in 11..99 -> "$days يوماً"
            else -> "$days يوم"
        }
    }

    fun formatPagesCount(pages: Int): String {
        return when {
            pages == 1 -> "صفحة واحدة"
            pages == 2 -> "صفحتان"
            pages in 3..10 -> "$pages صفحات"
            else -> "$pages صفحة"
        }
    }

    fun formatAyahsCount(ayahs: Int): String {
        return when {
            ayahs == 1 -> "آية واحدة"
            ayahs == 2 -> "آيتان"
            ayahs in 3..10 -> "$ayahs آيات"
            else -> "$ayahs آية"
        }
    }

    fun formatEstimatedReadingTime(
        pageCount: Int,
        ayahCount: Int? = null,
        surahTotalAyahs: Int? = null
    ): String {
        val safePages = pageCount.coerceAtLeast(1)
        val totalMinutes = if (ayahCount != null && surahTotalAyahs != null && surahTotalAyahs > 0) {
            val ratio = (ayahCount.toDouble() / surahTotalAyahs.toDouble()).coerceIn(0.05, 1.0)
            ceil(safePages * 2.0 * ratio).toInt().coerceAtLeast(1)
        } else {
            (safePages * 2).coerceAtLeast(1)
        }
        val hours = totalMinutes / 60
        val mins = totalMinutes % 60
        return when {
            hours == 0 -> "حوالي ${formatMinutesCount(mins, genitive = true)}"
            mins == 0 -> "حوالي ${formatHoursCount(hours, genitive = true)}"
            else -> "حوالي ${formatHoursCount(hours, genitive = true)} و ${formatMinutesCount(mins, genitive = true)}"
        }
    }

    fun formatPageRangeSummary(startPage: Int, endPage: Int): String {
        val safeStart = startPage.coerceIn(1, QuranStructure.TOTAL_PAGES)
        val safeEnd = endPage.coerceIn(1, QuranStructure.TOTAL_PAGES)
        if (safeStart == safeEnd) {
            val surah = QuranStructure.getSurahAtPage(safeStart)
            return "سورة ${surah.nameArabic} • صفحة $safeStart (صفحة واحدة)"
        }
        val count = if (safeEnd >= safeStart) {
            safeEnd - safeStart + 1
        } else {
            QuranStructure.computePageCount(safeStart, safeEnd)
        }
        return "من ص $safeStart إلى ص $safeEnd (${formatPagesCount(count)})"
    }

    fun formatWirdCardSummary(alarm: AlarmItem): String {
        if (alarm.isAyahMode) {
            val surah = QuranStructure.getSurahByNumber(alarm.wirdSurahNumber!!)
            val sAyah = alarm.startAyah ?: 1
            val eAyah = alarm.endAyah ?: sAyah
            return if (sAyah == eAyah) {
                "سورة ${surah.nameArabic} • آية $sAyah (آية واحدة)"
            } else {
                "سورة ${surah.nameArabic} • آية $sAyah-$eAyah (${formatAyahsCount(alarm.dailyAyahCount!!)})"
            }
        }
        val surahAtStart = QuranStructure.getSurahAtPage(alarm.startPage)
        return if (alarm.pageCount == 1) {
            "سورة ${surahAtStart.nameArabic} • صفحة ${alarm.startPage}"
        } else {
            "سورة ${surahAtStart.nameArabic} • ص ${alarm.startPage}-${alarm.endPage} (${formatPagesCount(alarm.pageCount)})"
        }
    }

    fun getDefaultWorkdays(locale: Locale = Locale.getDefault()): Set<Int> {
        val firstDay = Calendar.getInstance(locale).firstDayOfWeek
        return if (firstDay == Calendar.MONDAY) {
            setOf(Calendar.MONDAY, Calendar.TUESDAY, Calendar.WEDNESDAY, Calendar.THURSDAY, Calendar.FRIDAY)
        } else {
            setOf(Calendar.SUNDAY, Calendar.MONDAY, Calendar.TUESDAY, Calendar.WEDNESDAY, Calendar.THURSDAY)
        }
    }

    fun formatRepeatDays(repeatDays: Set<Int>): String {
        if (repeatDays.isEmpty()) return "مرة واحدة"
        if (repeatDays.size == 7) return "كل يوم"

        val sunThuWorkdays = setOf(Calendar.SUNDAY, Calendar.MONDAY, Calendar.TUESDAY, Calendar.WEDNESDAY, Calendar.THURSDAY)
        val monFriWorkdays = setOf(Calendar.MONDAY, Calendar.TUESDAY, Calendar.WEDNESDAY, Calendar.THURSDAY, Calendar.FRIDAY)
        if (repeatDays == sunThuWorkdays || repeatDays == monFriWorkdays) return "وسط أيام الأسبوع"

        val friSatWeekend = setOf(Calendar.FRIDAY, Calendar.SATURDAY)
        val satSunWeekend = setOf(Calendar.SATURDAY, Calendar.SUNDAY)
        if (repeatDays == friSatWeekend || repeatDays == satSunWeekend) return "نهاية الأسبوع"

        val orderedDays = listOf(
            Calendar.SATURDAY,
            Calendar.SUNDAY,
            Calendar.MONDAY,
            Calendar.TUESDAY,
            Calendar.WEDNESDAY,
            Calendar.THURSDAY,
            Calendar.FRIDAY
        )

        return orderedDays.filter { repeatDays.contains(it) }.mapNotNull { DAY_NAMES[it] }.joinToString("، ")
    }

    val DAY_NAMES = mapOf(
        Calendar.SATURDAY to "السبت",
        Calendar.SUNDAY to "الأحد",
        Calendar.MONDAY to "الاثنين",
        Calendar.TUESDAY to "الثلاثاء",
        Calendar.WEDNESDAY to "الأربعاء",
        Calendar.THURSDAY to "الخميس",
        Calendar.FRIDAY to "الجمعة"
    )

    fun getDayName(dayOfWeek: Int): String? = DAY_NAMES[dayOfWeek]

    fun formatNextAlarmCountdown(
        triggerMillis: Long,
        fromMillis: Long = System.currentTimeMillis(),
        targetDayName: String? = null
    ): String {
        if (triggerMillis <= fromMillis) return "المنبه الآن"

        val fromCal = Calendar.getInstance().apply {
            timeInMillis = fromMillis
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val triggerCal = Calendar.getInstance().apply {
            timeInMillis = triggerMillis
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }

        val cleanDiffMs = triggerCal.timeInMillis - fromCal.timeInMillis
        val totalMinutes = if (cleanDiffMs > 0) {
            (cleanDiffMs / 60_000L).toInt()
        } else {
            0
        }

        val days = totalMinutes / (24 * 60)
        val remHours = (totalMinutes / 60) % 24
        val minutes = totalMinutes % 60

        val prefix = if (!targetDayName.isNullOrBlank()) "المنبه يوم $targetDayName خلال" else "المنبه خلال"

        if (days > 0) {
            val parts = buildList {
                add(formatDaysCount(days, genitive = true))
                if (remHours > 0) add(formatHoursCount(remHours, genitive = true))
                if (minutes > 0) add(formatMinutesCount(minutes, genitive = true))
            }
            return "$prefix ${parts.joinToString(" و ")}"
        }

        return when {
            remHours == 0 && totalMinutes == 0 -> "$prefix أقل من دقيقة"
            remHours == 0 -> "$prefix ${formatMinutesCount(totalMinutes, genitive = true)}"
            minutes == 0 -> "$prefix ${formatHoursCount(remHours, genitive = true)}"
            else -> "$prefix ${formatHoursCount(remHours, genitive = true)} و ${formatMinutesCount(minutes, genitive = true)}"
        }
    }

    fun formatCurrentDate(timeMillis: Long = System.currentTimeMillis()): String {
        val cal = Calendar.getInstance().apply { this.timeInMillis = timeMillis }
        val dayNames = DAY_NAMES
        val monthNames = arrayOf(
            "يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو",
            "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"
        )
        val dayOfWeek = dayNames[cal.get(Calendar.DAY_OF_WEEK)] ?: ""
        val dayOfMonth = String.format(Locale.US, "%02d", cal.get(Calendar.DAY_OF_MONTH))
        val month = monthNames[cal.get(Calendar.MONTH)]
        return "$dayOfWeek $dayOfMonth $month"
    }

    fun formatCurrentDigitalTime(timeMillis: Long = System.currentTimeMillis()): String {
        val cal = Calendar.getInstance().apply { this.timeInMillis = timeMillis }
        val hour = cal.get(Calendar.HOUR_OF_DAY)
        val minute = cal.get(Calendar.MINUTE)
        return String.format(Locale.US, "%02d:%02d", hour, minute)
    }

    fun computeNextAlarmCountdown(
        alarms: List<AlarmItem>,
        nowMillis: Long = System.currentTimeMillis()
    ): String {
        val nextEntry = alarms
            .filter { it.isEnabled }
            .map { it to it.getEffectiveNextTriggerMillis(nowMillis) }
            .minByOrNull { it.second }
            ?: return "لا توجد منبهات نشطة"

        val (alarm, nextTrigger) = nextEntry
        val targetDayName = if (alarm.repeatDays.size in 1..6) {
            val targetCal = Calendar.getInstance().apply { timeInMillis = nextTrigger }
            getDayName(targetCal.get(Calendar.DAY_OF_WEEK))
        } else {
            null
        }
        return formatNextAlarmCountdown(
            triggerMillis = nextTrigger,
            fromMillis = nowMillis,
            targetDayName = targetDayName
        )
    }

    fun formatDraftTriggerCountdown(
        hour12: Int,
        minute: Int,
        isAm: Boolean,
        repeatDays: Set<Int>,
        nowMillis: Long = System.currentTimeMillis()
    ): String {
        val current24 = toHour24(hour12, isAm)
        val previewAlarm = AlarmItem(id = 0, hour = current24, minute = minute, repeatDays = repeatDays)
        val trigger = previewAlarm.getNextTriggerMillis(nowMillis)
        val dayName = if (repeatDays.size in 1..6) {
            val targetCal = Calendar.getInstance().apply { timeInMillis = trigger }
            getDayName(targetCal.get(Calendar.DAY_OF_WEEK))
        } else {
            null
        }
        return "⏰ " + formatNextAlarmCountdown(
            triggerMillis = trigger,
            fromMillis = nowMillis,
            targetDayName = dayName
        )
    }

    fun buildWirdSelectionSummary(
        isAyahModeActive: Boolean,
        selectedStartSurah: Int,
        startAyahInput: Int,
        dailyAyahCountInput: Int,
        startPage: Int,
        endPage: Int,
        calculatedPageCount: Int
    ): WirdSelectionSummary {
        val safeCount = calculatedPageCount.coerceAtLeast(1)
        if (isAyahModeActive) {
            val sameSurah = QuranStructure.getSurahByNumber(selectedStartSurah)
            val safeStartAyah = startAyahInput.coerceIn(1, sameSurah.ayahCount)
            val safeDailyAyah = dailyAyahCountInput.coerceIn(1, sameSurah.ayahCount)
            val safeEndAyah = QuranStructure.computeEndAyah(selectedStartSurah, safeStartAyah, safeDailyAyah)
                ?: safeStartAyah
            val surahForecast = QuranStructure.calculateSurahWirdForecast(
                surahNumber = selectedStartSurah,
                startAyah = safeStartAyah,
                dailyAyahs = safeDailyAyah
            )
            val estimatedTime = formatEstimatedReadingTime(
                pageCount = safeCount,
                ayahCount = safeDailyAyah,
                surahTotalAyahs = sameSurah.ayahCount
            )
            val pagesLabel = if (startPage == endPage) {
                "صفحة $startPage (صفحة واحدة)"
            } else {
                "ص $startPage-$endPage (${formatPagesCount(safeCount)})"
            }
            val rangeText = "سورة ${sameSurah.nameArabic} • من آية $safeStartAyah إلى آية $safeEndAyah (${formatAyahsCount(safeDailyAyah)})"
            return WirdSelectionSummary(
                rangeText = rangeText,
                livePreviewHeadline = "معاينة الورد: سورة ${sameSurah.nameArabic} • من آية $safeStartAyah إلى آية $safeEndAyah (${formatAyahsCount(safeDailyAyah)} • $pagesLabel)",
                livePreviewSubline = "⏱ الوقت التقريبي للقراءة: $estimatedTime",
                forecastSummary = surahForecast.forecastSummary,
                estimatedTime = estimatedTime,
                pageCount = safeCount
            )
        }

        val rangeSummary = formatPageRangeSummary(startPage, endPage)
        val estimatedTime = formatEstimatedReadingTime(safeCount)
        val khatmaForecast = QuranStructure.calculateKhatmaForecast(startPage, safeCount)
        return WirdSelectionSummary(
            rangeText = rangeSummary,
            livePreviewHeadline = "معاينة الورد: $rangeSummary",
            livePreviewSubline = "إجمالي الورد: ${formatPagesCount(safeCount)} • ⏱ الوقت التقريبي: $estimatedTime",
            forecastSummary = khatmaForecast.forecastSummary,
            estimatedTime = estimatedTime,
            pageCount = safeCount
        )
    }
}
