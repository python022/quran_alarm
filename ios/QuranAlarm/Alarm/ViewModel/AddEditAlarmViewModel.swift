import Combine
import Foundation

public struct AlarmLabelPreset: Equatable, Identifiable {
    public var id: String { title }
    public let title: String
    public let fixedSurahNumber: Int?

    public static let allPresets: [AlarmLabelPreset] = [
        AlarmLabelPreset(title: "صلاة الفجر والورد القرآني", fixedSurahNumber: nil),
        AlarmLabelPreset(title: "قيام الليل والورد القرآني", fixedSurahNumber: nil),
        AlarmLabelPreset(title: "سورة الملك قبل النوم", fixedSurahNumber: 67),
        AlarmLabelPreset(title: "سورة الكهف الجمعة", fixedSurahNumber: 18)
    ]

    public static func find(byTitle title: String) -> AlarmLabelPreset? {
        allPresets.first { $0.title == title }
    }
}

/// Extracted business logic & state coordinator for creating/editing Quran alarms on iOS.
/// Fixes wrapped sequential range preservation near page 604, removes explicitTriggerMillis duplication,
/// and builds live preview configurations matching the user's selected wird.
@MainActor
public final class AddEditAlarmViewModel: ObservableObject {
    public let alarmToEdit: AlarmItem?
    public let existingAlarmIds: Set<Int>
    private let lineBoundsRepository: LineBoundsRepository

    public var isEditMode: Bool { alarmToEdit != nil }

    @Published public var hour12: Int
    @Published public var minute: Int
    @Published public var isAm: Bool
    @Published public var repeatDays: Set<Int>
    @Published public var isVibrate: Bool
    @Published public var label: String

    @Published public var selectionMode: WirdSelectionMode
    @Published public var selectedStartSurah: Int
    @Published public var selectedEndSurah: Int
    @Published public var useAyahCount: Bool
    @Published public var startAyahInput: Int
    @Published public var dailyAyahCountInput: Int
    @Published public var selectedStartHizb: Int
    @Published public var selectedEndHizb: Int
    @Published public var selectedStartJuz: Int
    @Published public var selectedEndJuz: Int
    @Published public var startPage: Int
    @Published public var endPage: Int

    /// Preserves original `pageCount` when editing a sequential alarm whose span wraps past page 604
    /// (e.g. `startPage = 602, pageCount = 5`) unless the user explicitly modifies the wird range.
    @Published public private(set) var preservedWrappedPageCount: Int?

    @Published public var isSequential: Bool
    @Published public var volumeLevel: Double
    @Published public var selectedSoundUri: String?
    @Published public var selectedSoundTitle: String

    @Published public var isSaving: Bool = false
    @Published public var isAlarmSaved: Bool = false
    @Published public var validationBannerMessage: String? = nil

    public var pendingCopiedURLs: [URL] = []

    public init(
        alarmToEdit: AlarmItem? = nil,
        existingAlarmIds: Set<Int> = [],
        lineBoundsRepository: LineBoundsRepository = AyahInfoLineBoundsRepositoryImpl()
    ) {
        self.alarmToEdit = alarmToEdit
        self.existingAlarmIds = existingAlarmIds
        self.lineBoundsRepository = lineBoundsRepository

        let initialHour24 = alarmToEdit?.hour ?? 5
        let initialStartPage = min(max(alarmToEdit?.startPage ?? 1, 1), QuranStructure.totalPages)
        let isWrapped: Bool
        let initialEndPage: Int
        if let edit = alarmToEdit {
            let rawSumEnd = edit.startPage + edit.pageCount - 1
            if !edit.isAyahMode && rawSumEnd > QuranStructure.totalPages {
                isWrapped = true
                initialEndPage = QuranStructure.computeEndPage(startPage: initialStartPage, pageCount: edit.pageCount)
            } else {
                isWrapped = false
                initialEndPage = min(max(rawSumEnd, initialStartPage), QuranStructure.totalPages)
            }
        } else {
            isWrapped = false
            initialEndPage = 1
        }

        let initialMode: WirdSelectionMode = {
            guard let edit = alarmToEdit else { return .pages }
            if edit.isAyahMode { return .surahs }
            if !isWrapped {
                let sSurah = QuranStructure.getSurahAtPage(initialStartPage)
                let eSurah = QuranStructure.getLastSurahAtPage(initialEndPage)
                if sSurah.startPage == initialStartPage && eSurah.endPage == initialEndPage {
                    return .surahs
                }
            }
            return .pages
        }()

        self.hour12 = AlarmUiFormatters.getHour12(initialHour24)
        self.minute = alarmToEdit?.minute ?? 0
        self.isAm = AlarmUiFormatters.isAm(initialHour24)
        self.repeatDays = alarmToEdit?.repeatDays ?? [
            AlarmItem.sunday, AlarmItem.monday, AlarmItem.tuesday, AlarmItem.wednesday,
            AlarmItem.thursday, AlarmItem.friday, AlarmItem.saturday
        ]
        self.isVibrate = alarmToEdit?.isVibrationEnabled ?? true
        self.label = alarmToEdit?.label ?? "صلاة الفجر والورد القرآني"
        self.selectionMode = initialMode
        self.selectedStartSurah = alarmToEdit?.wirdSurahNumber ?? QuranStructure.getSurahAtPage(initialStartPage).number
        self.selectedEndSurah = {
            if let surah = alarmToEdit?.wirdSurahNumber { return surah }
            if alarmToEdit != nil { return QuranStructure.getLastSurahAtPage(initialEndPage).number }
            return QuranStructure.getSurahAtPage(1).number
        }()
        self.useAyahCount = alarmToEdit?.isAyahMode ?? false
        self.startAyahInput = alarmToEdit?.startAyah ?? 1
        self.dailyAyahCountInput = alarmToEdit?.dailyAyahCount ?? 10
        self.selectedStartHizb = QuranStructure.getHizbAtPage(initialStartPage)
        self.selectedEndHizb = QuranStructure.getHizbAtPage(initialEndPage)
        self.selectedStartJuz = QuranStructure.getJuzAtPage(initialStartPage)
        self.selectedEndJuz = QuranStructure.getJuzAtPage(initialEndPage)
        self.startPage = initialStartPage
        self.endPage = initialEndPage
        self.preservedWrappedPageCount = isWrapped ? alarmToEdit?.pageCount : nil
        self.isSequential = alarmToEdit?.isSequential ?? true
        self.volumeLevel = Double(alarmToEdit?.volumeLevel ?? 100)
        self.selectedSoundUri = alarmToEdit?.soundUri
        self.selectedSoundTitle = AlarmUiFormatters.formatCompactSoundTitle(
            alarmToEdit?.soundTitle ?? AlarmSoundPresets.getTitleForUri(alarmToEdit?.soundUri)
        )
    }

    public var isAyahModeActive: Bool {
        selectionMode == .surahs && selectedStartSurah == selectedEndSurah && useAyahCount
    }

    public var isCurrentRangeInverted: Bool {
        if preservedWrappedPageCount != nil {
            return false
        }
        return !QuranStructure.isValidNonInvertedRange(startPage: startPage, endPage: endPage)
            || (selectionMode == .surahs && selectedStartSurah > selectedEndSurah)
            || (selectionMode == .ahzab && selectedStartHizb > selectedEndHizb)
            || (selectionMode == .ajzaa && selectedStartJuz > selectedEndJuz)
    }

    public var calculatedPageCount: Int {
        if let wrapped = preservedWrappedPageCount {
            return max(wrapped, 1)
        }
        if QuranStructure.isValidNonInvertedRange(startPage: startPage, endPage: endPage) {
            return (try? QuranStructure.computeNonInvertedPageCount(startPage: startPage, endPage: endPage)) ?? 1
        }
        return 1
    }

    public var effectiveEndPage: Int {
        if let wrapped = preservedWrappedPageCount {
            return QuranStructure.computeEndPage(startPage: startPage, pageCount: wrapped)
        }
        return endPage
    }

    public var draftCountdownText: String {
        AlarmUiFormatters.formatDraftTriggerCountdown(
            hour12: hour12,
            minute: minute,
            isAm: isAm,
            repeatDays: repeatDays
        )
    }

    public var wirdSelectionSummary: WirdSelectionSummary {
        AlarmUiFormatters.buildWirdSelectionSummary(
            isAyahModeActive: isAyahModeActive,
            selectedStartSurah: selectedStartSurah,
            startAyahInput: startAyahInput,
            dailyAyahCountInput: dailyAyahCountInput,
            startPage: startPage,
            endPage: effectiveEndPage,
            calculatedPageCount: calculatedPageCount
        )
    }

    public func syncPagesToMode(_ mode: WirdSelectionMode) {
        if mode != selectionMode || mode != .pages {
            preservedWrappedPageCount = nil
        }
        selectionMode = mode
        if mode != .surahs {
            useAyahCount = false
        }
        switch mode {
        case .surahs:
            if !(selectedStartSurah == selectedEndSurah && useAyahCount) {
                let sPage = QuranStructure.getSurahByNumber(selectedStartSurah).startPage
                let ePage = QuranStructure.getSurahByNumber(selectedEndSurah).endPage
                startPage = sPage
                endPage = max(sPage, ePage)
            }
        case .ahzab:
            let sPage = QuranStructure.getStartPageForHizb(selectedStartHizb)
            let ePage = QuranStructure.getEndPageForHizb(selectedEndHizb)
            startPage = sPage
            endPage = max(sPage, ePage)
        case .ajzaa:
            let sPage = QuranStructure.getStartPageForJuz(selectedStartJuz)
            let ePage = QuranStructure.getEndPageForJuz(selectedEndJuz)
            startPage = sPage
            endPage = max(sPage, ePage)
        case .pages:
            if preservedWrappedPageCount != nil && endPage < startPage {
                // Keep wrapped preview intact when tapping already-active .pages pill
                break
            }
        }
    }

    public func selectStartSurah(_ surahNum: Int) {
        preservedWrappedPageCount = nil
        selectedStartSurah = surahNum
        if selectedEndSurah < selectedStartSurah {
            selectedEndSurah = selectedStartSurah
            endPage = QuranStructure.getSurahByNumber(selectedEndSurah).endPage
        }
        if selectedStartSurah != selectedEndSurah {
            useAyahCount = false
        } else {
            let maxAyahs = QuranStructure.getSurahByNumber(surahNum).ayahCount
            startAyahInput = min(max(startAyahInput, 1), maxAyahs)
            dailyAyahCountInput = min(max(dailyAyahCountInput, 1), maxAyahs)
        }
        if !useAyahCount {
            let sPage = QuranStructure.getSurahByNumber(selectedStartSurah).startPage
            startPage = sPage
            if endPage < sPage {
                endPage = max(QuranStructure.getSurahByNumber(selectedEndSurah).endPage, sPage)
            }
        }
    }

    public func selectEndSurah(_ surahNum: Int) {
        preservedWrappedPageCount = nil
        let valid = surahNum < selectedStartSurah ? selectedStartSurah : surahNum
        selectedEndSurah = valid
        if selectedStartSurah != selectedEndSurah {
            useAyahCount = false
        } else {
            let maxAyahs = QuranStructure.getSurahByNumber(valid).ayahCount
            startAyahInput = min(max(startAyahInput, 1), maxAyahs)
            dailyAyahCountInput = min(max(dailyAyahCountInput, 1), maxAyahs)
        }
        if !useAyahCount {
            let ePage = QuranStructure.getSurahByNumber(selectedEndSurah).endPage
            endPage = max(startPage, ePage)
        }
    }

    public func selectStartHizb(_ hizbNum: Int) {
        preservedWrappedPageCount = nil
        selectedStartHizb = hizbNum
        if selectedEndHizb < selectedStartHizb {
            selectedEndHizb = selectedStartHizb
            endPage = QuranStructure.getEndPageForHizb(selectedEndHizb)
        }
        startPage = QuranStructure.getStartPageForHizb(selectedStartHizb)
        if endPage < startPage { endPage = startPage }
    }

    public func selectEndHizb(_ hizbNum: Int) {
        preservedWrappedPageCount = nil
        selectedEndHizb = hizbNum < selectedStartHizb ? selectedStartHizb : hizbNum
        endPage = max(startPage, QuranStructure.getEndPageForHizb(selectedEndHizb))
    }

    public func selectStartJuz(_ juzNum: Int) {
        preservedWrappedPageCount = nil
        selectedStartJuz = juzNum
        if selectedEndJuz < selectedStartJuz {
            selectedEndJuz = selectedStartJuz
            endPage = QuranStructure.getEndPageForJuz(selectedEndJuz)
        }
        startPage = QuranStructure.getStartPageForJuz(selectedStartJuz)
        if endPage < startPage { endPage = startPage }
    }

    public func selectEndJuz(_ juzNum: Int) {
        preservedWrappedPageCount = nil
        selectedEndJuz = juzNum < selectedStartJuz ? selectedStartJuz : juzNum
        endPage = max(startPage, QuranStructure.getEndPageForJuz(selectedEndJuz))
    }

    public func selectStartPage(_ page: Int) {
        preservedWrappedPageCount = nil
        startPage = page
        if endPage < startPage { endPage = startPage }
    }

    public func selectEndPage(_ page: Int) {
        preservedWrappedPageCount = nil
        endPage = page < startPage ? startPage : page
    }

    public func selectQuickPortion(targetEndPage: Int) {
        preservedWrappedPageCount = nil
        selectionMode = .pages
        useAyahCount = false
        endPage = min(max(targetEndPage, startPage), QuranStructure.totalPages)
    }

    public func toggleAyahCount(_ enabled: Bool) {
        preservedWrappedPageCount = nil
        let sameSurah = QuranStructure.getSurahByNumber(selectedStartSurah)
        useAyahCount = enabled
        if enabled {
            startAyahInput = min(max(startAyahInput, 1), sameSurah.ayahCount)
            dailyAyahCountInput = min(max(dailyAyahCountInput, 1), sameSurah.ayahCount)
        } else {
            startPage = sameSurah.startPage
            endPage = sameSurah.endPage
        }
    }

    public func applyLabelPreset(_ preset: AlarmLabelPreset) {
        label = preset.title
        guard let surahNumber = preset.fixedSurahNumber else { return }
        preservedWrappedPageCount = nil
        let surah = QuranStructure.getSurahByNumber(surahNumber)
        selectionMode = .surahs
        selectedStartSurah = surah.number
        selectedEndSurah = surah.number
        useAyahCount = false
        startPage = surah.startPage
        endPage = surah.endPage
        isSequential = false
    }

    public func syncAyahPagesIfActive() async {
        guard isAyahModeActive else { return }
        let surah = QuranStructure.getSurahByNumber(selectedStartSurah)
        let safeStart = min(max(startAyahInput, 1), surah.ayahCount)
        let safeEnd = QuranStructure.computeEndAyah(
            surahNumber: selectedStartSurah,
            startAyah: safeStart,
            dailyAyahCount: dailyAyahCountInput
        ) ?? safeStart
        if let range = await lineBoundsRepository.getAyahRangeInfo(
            surahNumber: selectedStartSurah,
            startAyah: safeStart,
            endAyah: safeEnd
        ) {
            preservedWrappedPageCount = nil
            startPage = range.startPage
            endPage = max(range.startPage, range.endPage)
        }
    }

    public func buildPreviewConfiguration() -> PreviewAlarmConfiguration {
        let savedSurah = isAyahModeActive ? selectedStartSurah : nil
        let maxAyahs = savedSurah.map { QuranStructure.getSurahByNumber($0).ayahCount }
        let savedStartAyah = maxAyahs.map { min(max(startAyahInput, 1), $0) }
        let savedDailyAyahs = maxAyahs.map { min(max(dailyAyahCountInput, 1), $0) }
        return PreviewAlarmConfiguration(
            startPage: startPage,
            pageCount: calculatedPageCount,
            volumeLevel: Int(volumeLevel),
            isVibrate: isVibrate,
            soundUri: selectedSoundUri,
            wirdSurahNumber: savedSurah,
            startAyah: savedStartAyah,
            dailyAyahCount: savedDailyAyahs,
            label: "معاينة منبه الورد القرآني"
        )
    }

    public func buildAlarmForSave() async -> AlarmItem? {
        if isCurrentRangeInverted {
            validationBannerMessage = "لا يمكن حفظ نطاق معكوس: يجب أن تكون البداية قبل أو مساوية للنهاية"
            return nil
        }

        var resolvedStartPage = startPage
        var resolvedEndPage = endPage
        var resolvedPageCount = calculatedPageCount

        let savedSurahNumber: Int? = isAyahModeActive ? selectedStartSurah : nil
        let savedMaxAyahs = savedSurahNumber.map { QuranStructure.getSurahByNumber($0).ayahCount }
        let savedStartAyah = savedMaxAyahs.map { min(max(startAyahInput, 1), $0) }
        let savedDailyAyahCount = savedMaxAyahs.map { min(max(dailyAyahCountInput, 1), $0) }

        if let surahNum = savedSurahNumber, let sAyah = savedStartAyah, let daily = savedDailyAyahCount {
            let endAyah = QuranStructure.computeEndAyah(surahNumber: surahNum, startAyah: sAyah, dailyAyahCount: daily) ?? sAyah
            if let range = await lineBoundsRepository.getAyahRangeInfo(
                surahNumber: surahNum,
                startAyah: sAyah,
                endAyah: endAyah
            ) {
                resolvedStartPage = range.startPage
                resolvedEndPage = range.endPage
                resolvedPageCount = QuranStructure.computePageCount(startPage: range.startPage, endPage: range.endPage)
            }
        } else if preservedWrappedPageCount == nil {
            guard QuranStructure.isValidNonInvertedRange(startPage: resolvedStartPage, endPage: resolvedEndPage) else {
                validationBannerMessage = "لا يمكن حفظ نطاق معكوس: يجب أن تكون البداية قبل أو مساوية للنهاية"
                return nil
            }
            resolvedPageCount = (try? QuranStructure.computeNonInvertedPageCount(
                startPage: resolvedStartPage,
                endPage: resolvedEndPage
            )) ?? 1
        }

        let final24Hour = AlarmUiFormatters.toHour24(hour12: hour12, isAm: isAm)
        let idToSave = alarmToEdit?.id ?? Self.generateSafeAlarmId(existingAlarmIds: existingAlarmIds)
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)

        // Leave explicitTriggerMillis nil here; AlarmViewModel.saveAlarm is the single source of truth.
        do {
            return try AlarmItem.validated(
                id: idToSave,
                hour: final24Hour,
                minute: minute,
                repeatDays: repeatDays,
                isEnabled: true,
                isVibrationEnabled: isVibrate,
                label: trimmedLabel.isEmpty ? "ورد القرآن الكريم" : trimmedLabel,
                targetPage: resolvedStartPage,
                startPage: resolvedStartPage,
                pageCount: resolvedPageCount,
                volumeLevel: Int(volumeLevel),
                soundUri: selectedSoundUri,
                explicitTriggerMillis: nil,
                snoozeTriggerMillis: nil,
                isSequential: isSequential,
                soundTitle: AlarmUiFormatters.formatCompactSoundTitle(selectedSoundTitle),
                wirdSurahNumber: savedSurahNumber,
                startAyah: savedStartAyah,
                dailyAyahCount: savedDailyAyahCount
            )
        } catch {
            validationBannerMessage = "يرجى التحقق من صحة قيم المنبه المختارة"
            return nil
        }
    }

    public static func generateSafeAlarmId(existingAlarmIds: Set<Int>) -> Int {
        let startCandidate = max(Int(AlarmItem.currentMillis() % 99_999), 1)
        var candidate = startCandidate
        for _ in 0..<99_999 {
            if !existingAlarmIds.contains(candidate) { return candidate }
            candidate = (candidate % 99_999) + 1
        }
        return startCandidate
    }
}
