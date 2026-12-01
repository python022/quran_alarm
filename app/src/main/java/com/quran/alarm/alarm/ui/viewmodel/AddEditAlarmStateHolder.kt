package com.quran.alarm.alarm.ui.viewmodel

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.setValue
import com.quran.alarm.alarm.domain.model.AlarmItem
import com.quran.alarm.alarm.domain.model.AlarmSoundPresets
import com.quran.alarm.alarm.domain.model.QuranStructure
import com.quran.alarm.alarm.domain.model.WirdSelectionMode
import com.quran.alarm.ui.AlarmUiFormatters
import java.util.Calendar

data class AlarmLabelPreset(
    val title: String,
    val fixedSurahNumber: Int? = null
) {
    companion object {
        val ALL_PRESETS = listOf(
            AlarmLabelPreset("صلاة الفجر والورد القرآني"),
            AlarmLabelPreset("قيام الليل والورد القرآني"),
            AlarmLabelPreset("سورة الملك قبل النوم", fixedSurahNumber = 67),
            AlarmLabelPreset("سورة الكهف الجمعة", fixedSurahNumber = 18)
        )

        fun findByTitle(title: String): AlarmLabelPreset? = ALL_PRESETS.firstOrNull { it.title == title }
    }
}

data class AddEditPreviewPayload(
    val startPage: Int,
    val pageCount: Int,
    val volumeLevel: Int,
    val isVibrate: Boolean,
    val soundUri: String?,
    val wirdSurahNumber: Int?,
    val startAyah: Int?,
    val dailyAyahCount: Int?
)

/**
 * Pure Kotlin state holder for Add/Edit alarm configuration.
 * Preserves wrapped sequential ranges past page 604 unless the user edits the wird range,
 * delegates `explicitTriggerMillis` calculation to `AlarmViewModel.saveAlarm`,
 * and derives live preview payloads from the currently selected wird.
 */
class AddEditAlarmStateHolder(
    val alarmToEdit: AlarmItem? = null,
    val existingAlarmIds: Set<Int> = emptySet()
) {
    val isEditMode: Boolean = alarmToEdit != null

    private val initialHour24 = alarmToEdit?.hour ?: 5
    private val initialStartPage = (alarmToEdit?.startPage ?: 1).coerceIn(1, QuranStructure.TOTAL_PAGES)
    private val initiallyWrapped: Boolean
    private val initialEndPage: Int

    init {
        if (alarmToEdit != null) {
            val rawSumEnd = alarmToEdit.startPage + alarmToEdit.pageCount - 1
            if (!alarmToEdit.isAyahMode && rawSumEnd > QuranStructure.TOTAL_PAGES) {
                initiallyWrapped = true
                initialEndPage = QuranStructure.computeEndPage(initialStartPage, alarmToEdit.pageCount)
            } else {
                initiallyWrapped = false
                initialEndPage = rawSumEnd.coerceIn(initialStartPage, QuranStructure.TOTAL_PAGES)
            }
        } else {
            initiallyWrapped = false
            initialEndPage = 1
        }
    }

    private val initialMode: WirdSelectionMode = if (alarmToEdit != null) {
        if (alarmToEdit.isAyahMode) {
            WirdSelectionMode.SURAHS
        } else if (!initiallyWrapped) {
            val sSurah = QuranStructure.getSurahAtPage(initialStartPage)
            val eSurah = QuranStructure.getLastSurahAtPage(initialEndPage)
            if (sSurah.startPage == initialStartPage && eSurah.endPage == initialEndPage) {
                WirdSelectionMode.SURAHS
            } else {
                WirdSelectionMode.PAGES
            }
        } else {
            WirdSelectionMode.PAGES
        }
    } else {
        WirdSelectionMode.PAGES
    }

    var hour12 by mutableIntStateOf(AlarmUiFormatters.getHour12(initialHour24))
    var minute by mutableIntStateOf(alarmToEdit?.minute ?: 0)
    var isAm by mutableStateOf(AlarmUiFormatters.isAm(initialHour24))
    var repeatDays by mutableStateOf(
        alarmToEdit?.repeatDays ?: setOf(
            Calendar.SUNDAY, Calendar.MONDAY, Calendar.TUESDAY, Calendar.WEDNESDAY,
            Calendar.THURSDAY, Calendar.FRIDAY, Calendar.SATURDAY
        )
    )
    var isVibrate by mutableStateOf(alarmToEdit?.isVibrationEnabled ?: true)
    var label by mutableStateOf(alarmToEdit?.label ?: "صلاة الفجر والورد القرآني")

    var selectionMode by mutableStateOf(initialMode)
    var selectedStartSurah by mutableIntStateOf(
        alarmToEdit?.wirdSurahNumber ?: QuranStructure.getSurahAtPage(initialStartPage).number
    )
    var selectedEndSurah by mutableIntStateOf(
        when {
            alarmToEdit?.wirdSurahNumber != null -> alarmToEdit.wirdSurahNumber
            alarmToEdit != null -> QuranStructure.getLastSurahAtPage(initialEndPage).number
            else -> QuranStructure.getSurahAtPage(1).number
        }
    )
    var useAyahCount by mutableStateOf(alarmToEdit?.isAyahMode ?: false)
    var startAyahInput by mutableIntStateOf(alarmToEdit?.startAyah ?: 1)
    var dailyAyahCountInput by mutableIntStateOf(alarmToEdit?.dailyAyahCount ?: 10)
    var selectedStartHizb by mutableIntStateOf(QuranStructure.getHizbAtPage(initialStartPage))
    var selectedEndHizb by mutableIntStateOf(QuranStructure.getHizbAtPage(initialEndPage))
    var selectedStartJuz by mutableIntStateOf(QuranStructure.getJuzAtPage(initialStartPage))
    var selectedEndJuz by mutableIntStateOf(QuranStructure.getJuzAtPage(initialEndPage))
    var startPage by mutableIntStateOf(initialStartPage)
    var endPage by mutableIntStateOf(initialEndPage)
    var preservedWrappedPageCount by mutableStateOf(if (initiallyWrapped) alarmToEdit?.pageCount else null)
        private set

    var isSequential by mutableStateOf(alarmToEdit?.isSequential ?: true)
    var volumeLevel by mutableFloatStateOf(alarmToEdit?.volumeLevel?.toFloat() ?: 100f)
    var selectedSoundUri by mutableStateOf(alarmToEdit?.soundUri)
    var selectedSoundTitle by mutableStateOf(
        AlarmUiFormatters.formatCompactSoundTitle(
            alarmToEdit?.soundTitle ?: AlarmSoundPresets.getTitleForUri(alarmToEdit?.soundUri)
        )
    )
    var pendingCopiedPaths by mutableStateOf(emptyList<String>())

    val isAyahModeActive: Boolean
        get() = selectionMode == WirdSelectionMode.SURAHS &&
            selectedStartSurah == selectedEndSurah &&
            useAyahCount

    val isCurrentRangeInverted: Boolean
        get() {
            if (preservedWrappedPageCount != null) return false
            return !QuranStructure.isValidNonInvertedRange(startPage, endPage) ||
                (selectionMode == WirdSelectionMode.SURAHS && selectedStartSurah > selectedEndSurah) ||
                (selectionMode == WirdSelectionMode.AHZAB && selectedStartHizb > selectedEndHizb) ||
                (selectionMode == WirdSelectionMode.AJZAA && selectedStartJuz > selectedEndJuz)
        }

    val calculatedPageCount: Int
        get() {
            val wrapped = preservedWrappedPageCount
            if (wrapped != null) return wrapped.coerceAtLeast(1)
            return if (QuranStructure.isValidNonInvertedRange(startPage, endPage)) {
                QuranStructure.computeNonInvertedPageCount(startPage, endPage)
            } else {
                1
            }
        }

    val effectiveEndPage: Int
        get() {
            val wrapped = preservedWrappedPageCount
            return if (wrapped != null) {
                QuranStructure.computeEndPage(startPage, wrapped)
            } else {
                endPage
            }
        }

    fun computeDraftCountdownText(nowMillis: Long = System.currentTimeMillis()): String =
        AlarmUiFormatters.formatDraftTriggerCountdown(
            hour12 = hour12,
            minute = minute,
            isAm = isAm,
            repeatDays = repeatDays,
            nowMillis = nowMillis
        )

    val wirdSelectionSummary: com.quran.alarm.ui.WirdSelectionSummary
        get() = AlarmUiFormatters.buildWirdSelectionSummary(
            isAyahModeActive = isAyahModeActive,
            selectedStartSurah = selectedStartSurah,
            startAyahInput = startAyahInput,
            dailyAyahCountInput = dailyAyahCountInput,
            startPage = startPage,
            endPage = effectiveEndPage,
            calculatedPageCount = calculatedPageCount
        )

    fun syncPagesToMode(mode: WirdSelectionMode) {
        if (mode != selectionMode || mode != WirdSelectionMode.PAGES) {
            preservedWrappedPageCount = null
        }
        selectionMode = mode
        if (mode != WirdSelectionMode.SURAHS) {
            useAyahCount = false
        }
        when (mode) {
            WirdSelectionMode.SURAHS -> {
                if (!(selectedStartSurah == selectedEndSurah && useAyahCount)) {
                    val sPage = QuranStructure.getSurahByNumber(selectedStartSurah).startPage
                    val ePage = QuranStructure.getSurahByNumber(selectedEndSurah).endPage
                    startPage = sPage
                    endPage = maxOf(sPage, ePage)
                }
            }
            WirdSelectionMode.AHZAB -> {
                val sPage = QuranStructure.getStartPageForHizb(selectedStartHizb)
                val ePage = QuranStructure.getEndPageForHizb(selectedEndHizb)
                startPage = sPage
                endPage = maxOf(sPage, ePage)
            }
            WirdSelectionMode.AJZAA -> {
                val sPage = QuranStructure.getStartPageForJuz(selectedStartJuz)
                val ePage = QuranStructure.getEndPageForJuz(selectedEndJuz)
                startPage = sPage
                endPage = maxOf(sPage, ePage)
            }
            WirdSelectionMode.PAGES -> Unit
        }
    }

    fun selectStartSurah(surahNum: Int) {
        preservedWrappedPageCount = null
        selectedStartSurah = surahNum
        if (selectedEndSurah < selectedStartSurah) {
            selectedEndSurah = selectedStartSurah
            endPage = QuranStructure.getSurahByNumber(selectedEndSurah).endPage
        }
        if (selectedStartSurah != selectedEndSurah) {
            useAyahCount = false
        } else {
            val maxAyahs = QuranStructure.getSurahByNumber(surahNum).ayahCount
            startAyahInput = startAyahInput.coerceIn(1, maxAyahs)
            dailyAyahCountInput = dailyAyahCountInput.coerceIn(1, maxAyahs)
        }
        if (!useAyahCount) {
            val sPage = QuranStructure.getSurahByNumber(selectedStartSurah).startPage
            startPage = sPage
            if (endPage < sPage) {
                endPage = QuranStructure.getSurahByNumber(selectedEndSurah).endPage.coerceAtLeast(sPage)
            }
        }
    }

    fun selectEndSurah(surahNum: Int) {
        preservedWrappedPageCount = null
        val valid = if (surahNum < selectedStartSurah) selectedStartSurah else surahNum
        selectedEndSurah = valid
        if (selectedStartSurah != selectedEndSurah) {
            useAyahCount = false
        } else {
            val maxAyahs = QuranStructure.getSurahByNumber(valid).ayahCount
            startAyahInput = startAyahInput.coerceIn(1, maxAyahs)
            dailyAyahCountInput = dailyAyahCountInput.coerceIn(1, maxAyahs)
        }
        if (!useAyahCount) {
            val ePage = QuranStructure.getSurahByNumber(selectedEndSurah).endPage
            endPage = maxOf(startPage, ePage)
        }
    }

    fun selectStartHizb(hizbNum: Int) {
        preservedWrappedPageCount = null
        selectedStartHizb = hizbNum
        if (selectedEndHizb < selectedStartHizb) {
            selectedEndHizb = selectedStartHizb
            endPage = QuranStructure.getEndPageForHizb(selectedEndHizb)
        }
        startPage = QuranStructure.getStartPageForHizb(selectedStartHizb)
        if (endPage < startPage) endPage = startPage
    }

    fun selectEndHizb(hizbNum: Int) {
        preservedWrappedPageCount = null
        selectedEndHizb = if (hizbNum < selectedStartHizb) selectedStartHizb else hizbNum
        endPage = maxOf(startPage, QuranStructure.getEndPageForHizb(selectedEndHizb))
    }

    fun selectStartJuz(juzNum: Int) {
        preservedWrappedPageCount = null
        selectedStartJuz = juzNum
        if (selectedEndJuz < selectedStartJuz) {
            selectedEndJuz = selectedStartJuz
            endPage = QuranStructure.getEndPageForJuz(selectedEndJuz)
        }
        startPage = QuranStructure.getStartPageForJuz(selectedStartJuz)
        if (endPage < startPage) endPage = startPage
    }

    fun selectEndJuz(juzNum: Int) {
        preservedWrappedPageCount = null
        selectedEndJuz = if (juzNum < selectedStartJuz) selectedStartJuz else juzNum
        endPage = maxOf(startPage, QuranStructure.getEndPageForJuz(selectedEndJuz))
    }

    fun selectStartPage(page: Int) {
        preservedWrappedPageCount = null
        startPage = page
        if (endPage < startPage) endPage = startPage
    }

    fun selectEndPage(page: Int) {
        preservedWrappedPageCount = null
        endPage = if (page < startPage) startPage else page
    }

    fun selectQuickPortion(targetEndPage: Int) {
        preservedWrappedPageCount = null
        selectionMode = WirdSelectionMode.PAGES
        useAyahCount = false
        endPage = targetEndPage.coerceIn(startPage, QuranStructure.TOTAL_PAGES)
    }

    fun toggleAyahCount(enabled: Boolean) {
        preservedWrappedPageCount = null
        val sameSurah = QuranStructure.getSurahByNumber(selectedStartSurah)
        useAyahCount = enabled
        if (enabled) {
            startAyahInput = startAyahInput.coerceIn(1, sameSurah.ayahCount)
            dailyAyahCountInput = dailyAyahCountInput.coerceIn(1, sameSurah.ayahCount)
        } else {
            startPage = sameSurah.startPage
            endPage = sameSurah.endPage
        }
    }

    fun updateAyahPagesFromRange(rangeStartPage: Int, rangeEndPage: Int) {
        preservedWrappedPageCount = null
        startPage = rangeStartPage
        endPage = maxOf(rangeStartPage, rangeEndPage)
    }

    fun applyLabelPreset(preset: AlarmLabelPreset) {
        label = preset.title
        val surahNumber = preset.fixedSurahNumber ?: return
        preservedWrappedPageCount = null
        val surah = QuranStructure.getSurahByNumber(surahNumber)
        selectionMode = WirdSelectionMode.SURAHS
        selectedStartSurah = surah.number
        selectedEndSurah = surah.number
        useAyahCount = false
        startPage = surah.startPage
        endPage = surah.endPage
        isSequential = false
    }

    fun buildPreviewPayload(): AddEditPreviewPayload {
        val savedSurah = if (isAyahModeActive) selectedStartSurah else null
        val maxAyahs = savedSurah?.let { QuranStructure.getSurahByNumber(it).ayahCount }
        return AddEditPreviewPayload(
            startPage = startPage,
            pageCount = calculatedPageCount,
            volumeLevel = volumeLevel.toInt(),
            isVibrate = isVibrate,
            soundUri = selectedSoundUri,
            wirdSurahNumber = savedSurah,
            startAyah = maxAyahs?.let { startAyahInput.coerceIn(1, it) },
            dailyAyahCount = maxAyahs?.let { dailyAyahCountInput.coerceIn(1, it) }
        )
    }

    /**
     * Builds the [AlarmItem] to hand to `AlarmViewModel.saveAlarm` (leaving `explicitTriggerMillis`
     * null so `AlarmViewModel` computes it in one place).
     */
    fun buildAlarmItem(
        ayahResolvedStartPage: Int? = null,
        ayahResolvedEndPage: Int? = null
    ): AlarmItem? {
        if (isCurrentRangeInverted) return null

        val savedSurahNumber = if (isAyahModeActive) selectedStartSurah else null
        val savedMaxAyahs = savedSurahNumber?.let { QuranStructure.getSurahByNumber(it).ayahCount }
        val savedStartAyah = savedMaxAyahs?.let { startAyahInput.coerceIn(1, it) }
        val savedDailyAyahCount = savedMaxAyahs?.let { dailyAyahCountInput.coerceIn(1, it) }

        val resolvedStartPage = ayahResolvedStartPage ?: startPage
        val resolvedEndPage = ayahResolvedEndPage ?: endPage
        val finalPageCount = when {
            savedSurahNumber != null -> QuranStructure.computePageCount(resolvedStartPage, resolvedEndPage)
            preservedWrappedPageCount != null -> preservedWrappedPageCount!!.coerceAtLeast(1)
            else -> {
                if (!QuranStructure.isValidNonInvertedRange(resolvedStartPage, resolvedEndPage)) return null
                QuranStructure.computeNonInvertedPageCount(resolvedStartPage, resolvedEndPage)
            }
        }

        val final24Hour = AlarmUiFormatters.toHour24(hour12, isAm)
        val idToSave = alarmToEdit?.id ?: generateSafeAlarmId(existingAlarmIds)

        return AlarmItem(
            id = idToSave,
            hour = final24Hour,
            minute = minute,
            repeatDays = repeatDays,
            isEnabled = true,
            isVibrationEnabled = isVibrate,
            label = label.ifBlank { "ورد القرآن الكريم" },
            targetPage = resolvedStartPage,
            startPage = resolvedStartPage,
            pageCount = finalPageCount,
            volumeLevel = volumeLevel.toInt(),
            soundUri = selectedSoundUri,
            explicitTriggerMillis = null,
            snoozeTriggerMillis = null,
            soundTitle = AlarmUiFormatters.formatCompactSoundTitle(selectedSoundTitle),
            isSequential = isSequential,
            wirdSurahNumber = savedSurahNumber,
            startAyah = savedStartAyah,
            dailyAyahCount = savedDailyAyahCount
        )
    }

    companion object {
        fun generateSafeAlarmId(existingAlarmIds: Set<Int>): Int {
            val startCandidate = ((System.currentTimeMillis() % 99_999L).toInt()).coerceAtLeast(1)
            var candidate = startCandidate
            repeat(99_999) {
                if (candidate !in existingAlarmIds) return candidate
                candidate = (candidate % 99_999) + 1
            }
            return startCandidate
        }

        fun saver(alarmToEdit: AlarmItem?, existingAlarmIds: Set<Int>): Saver<AddEditAlarmStateHolder, Any> =
            listSaver(
                save = { holder ->
                    listOf(
                        holder.hour12,
                        holder.minute,
                        holder.isAm,
                        holder.repeatDays.toList(),
                        holder.isVibrate,
                        holder.label,
                        holder.selectionMode.name,
                        holder.selectedStartSurah,
                        holder.selectedEndSurah,
                        holder.useAyahCount,
                        holder.startAyahInput,
                        holder.dailyAyahCountInput,
                        holder.selectedStartHizb,
                        holder.selectedEndHizb,
                        holder.selectedStartJuz,
                        holder.selectedEndJuz,
                        holder.startPage,
                        holder.endPage,
                        holder.preservedWrappedPageCount ?: -1,
                        holder.isSequential,
                        holder.volumeLevel,
                        holder.selectedSoundUri ?: "",
                        holder.selectedSoundTitle,
                        holder.pendingCopiedPaths
                    )
                },
                restore = { list ->
                    @Suppress("UNCHECKED_CAST")
                    AddEditAlarmStateHolder(alarmToEdit, existingAlarmIds).apply {
                        hour12 = list[0] as Int
                        minute = list[1] as Int
                        isAm = list[2] as Boolean
                        repeatDays = (list[3] as List<Int>).toSet()
                        isVibrate = list[4] as Boolean
                        label = list[5] as String
                        selectionMode = runCatching { WirdSelectionMode.valueOf(list[6] as String) }
                            .getOrDefault(WirdSelectionMode.PAGES)
                        selectedStartSurah = list[7] as Int
                        selectedEndSurah = list[8] as Int
                        useAyahCount = list[9] as Boolean
                        startAyahInput = list[10] as Int
                        dailyAyahCountInput = list[11] as Int
                        selectedStartHizb = list[12] as Int
                        selectedEndHizb = list[13] as Int
                        selectedStartJuz = list[14] as Int
                        selectedEndJuz = list[15] as Int
                        startPage = list[16] as Int
                        endPage = list[17] as Int
                        val restoredWrapped = list[18] as Int
                        preservedWrappedPageCount = if (restoredWrapped > 0) restoredWrapped else null
                        isSequential = list[19] as Boolean
                        volumeLevel = list[20] as Float
                        val rawUri = list[21] as String
                        selectedSoundUri = rawUri.ifEmpty { null }
                        selectedSoundTitle = list[22] as String
                        pendingCopiedPaths = list[23] as List<String>
                    }
                }
            )
    }
}
