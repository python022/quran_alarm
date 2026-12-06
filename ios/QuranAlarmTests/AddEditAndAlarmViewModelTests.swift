import XCTest
@testable import QuranAlarm

@MainActor
final class AddEditAndAlarmViewModelTests: XCTestCase {

    func testEditingWrappedSequentialAlarmPreservesPageCountWhenTimeChanged() async {
        let wrappedAlarm = AlarmItem(
            id: 33,
            hour: 5,
            minute: 0,
            repeatDays: Set(1...7),
            isEnabled: true,
            targetPage: 602,
            startPage: 602,
            pageCount: 5,
            isSequential: true
        )
        let db = AyahInfoDatabase(bundle: .main)
        defer { db.close() }
        let vm = AddEditAlarmViewModel(
            alarmToEdit: wrappedAlarm,
            existingAlarmIds: [33],
            lineBoundsRepository: AyahInfoLineBoundsRepositoryImpl(database: db)
        )

        XCTAssertEqual(vm.preservedWrappedPageCount, 5)
        XCTAssertEqual(vm.calculatedPageCount, 5)
        XCTAssertEqual(vm.effectiveEndPage, 2)
        XCTAssertFalse(vm.isCurrentRangeInverted)

        // User only changes time and label
        vm.hour12 = 6
        vm.minute = 15
        vm.isAm = true
        vm.label = "فجر"

        let saved = await vm.buildAlarmForSave()
        XCTAssertEqual(saved?.startPage, 602)
        XCTAssertEqual(saved?.pageCount, 5)
        XCTAssertEqual(saved?.hour, 6)
        XCTAssertEqual(saved?.minute, 15)
        XCTAssertNil(saved?.explicitTriggerMillis, "explicitTriggerMillis must be computed once in AlarmViewModel")

        // Changing startPage clears wrapped preservation
        vm.selectStartPage(10)
        XCTAssertNil(vm.preservedWrappedPageCount)
    }

    func testLabelPresetsAndPreviewConfigurationReflectSelectedWird() {
        let vm = AddEditAlarmViewModel()
        vm.selectStartPage(293)
        vm.selectEndPage(304)
        vm.volumeLevel = 75
        vm.isVibrate = false
        vm.selectedSoundUri = AlarmSoundPresets.uriAdhanFajr

        let preview = vm.buildPreviewConfiguration()
        XCTAssertEqual(preview.startPage, 293)
        XCTAssertEqual(preview.pageCount, 12)
        XCTAssertEqual(preview.volumeLevel, 75)
        XCTAssertFalse(preview.isVibrate)
        XCTAssertEqual(preview.soundUri, AlarmSoundPresets.uriAdhanFajr)

        let mulkPreset = AlarmLabelPreset.allPresets.first { $0.fixedSurahNumber == 67 }!
        vm.applyLabelPreset(mulkPreset)
        XCTAssertEqual(vm.selectedStartSurah, 67)
        XCTAssertEqual(vm.selectedEndSurah, 67)
        XCTAssertEqual(vm.startPage, 562)
        XCTAssertEqual(vm.endPage, 564)
        XCTAssertFalse(vm.isSequential)
    }

    func testEasternArabicDigitsNormalizationInFormatterAndSurahSearch() {
        XCTAssertEqual(AlarmUiFormatters.normalizeDigitsToASCII("٢٩٣"), "293")
        XCTAssertEqual(AlarmUiFormatters.normalizeDigitsToASCII("۰۵۶"), "056")
        XCTAssertEqual(normalizeArabicForSearch("١٨"), "18")
        XCTAssertEqual(normalizeArabicForSearch("٢٩٣"), "293")
    }

    func testAlarmViewModelLifecycleAndSmartAudioManagerState() {
        let suiteName = "test.vm.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let repo = AlarmRepositoryImpl(userDefaults: defaults)
        let scheduler = NoOpAlarmScheduler()
        let vm = AlarmViewModel(repository: repo, scheduler: scheduler)

        let oneShot = AlarmItem(id: 5, hour: 5, minute: 0, repeatDays: [], isEnabled: true, startPage: 10, pageCount: 3)
        let prevEventId = vm.uiState.userMessageEventId
        vm.saveAlarm(oneShot)

        XCTAssertEqual(vm.uiState.alarms.count, 1)
        XCTAssertNotNil(repo.getAlarmById(5)?.explicitTriggerMillis)
        XCTAssertNotNil(vm.uiState.khatmaProgress)
        XCTAssertGreaterThan(vm.uiState.userMessageEventId, prevEventId)

        let secondEventId = vm.uiState.userMessageEventId
        vm.toggleAlarm(repo.getAlarmById(5)!, isEnabled: false)
        XCTAssertFalse(repo.getAlarmById(5)?.isEnabled ?? true)
        XCTAssertGreaterThan(vm.uiState.userMessageEventId, secondEventId)

        vm.deleteAlarm(5)
        XCTAssertTrue(vm.uiState.alarms.isEmpty)

        // SmartAlarmAudioManager state transitions
        let audio = SmartAlarmAudioManager()
        XCTAssertEqual(audio.playbackState, .idle)
        audio.previewSound(soundUriString: AlarmSoundPresets.uriQuranAlert, volumeLevel: 60)
        XCTAssertEqual(audio.playbackState, .blaring)
        audio.stopAlarm()
        XCTAssertEqual(audio.playbackState, .stopped)
    }

    func testDailyPrayerGroupPresetMultipliesKhatmaDailyPace() async {
        let suiteName = "test.vm.group.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let addVM = AddEditAlarmViewModel()
        addVM.applyDailySchedulePreset(.fivePrayers)
        addVM.selectStartPage(1)
        addVM.selectEndPage(4)

        XCTAssertTrue(addVM.isMultiTimeGroup)
        XCTAssertEqual(addVM.activeDailySessionsCount, 5)
        XCTAssertFalse(addVM.toggleDailySlotEnabled(0) && addVM.toggleDailySlotEnabled(1)
            && addVM.toggleDailySlotEnabled(2) && addVM.toggleDailySlotEnabled(3)
            && addVM.toggleDailySlotEnabled(4), "Last enabled slot must stay active")

        let addVM2 = AddEditAlarmViewModel()
        addVM2.applyDailySchedulePreset(.fivePrayers)
        addVM2.selectStartPage(1)
        addVM2.selectEndPage(4)
        let groupAlarm = await addVM2.buildAlarmForSave()
        XCTAssertNotNil(groupAlarm)
        XCTAssertEqual(groupAlarm?.dailyTimes.count, 5)
        XCTAssertEqual(groupAlarm?.pageCount, 4)

        let repo = AlarmRepositoryImpl(userDefaults: defaults)
        let vm = AlarmViewModel(repository: repo, scheduler: NoOpAlarmScheduler())
        vm.saveAlarm(groupAlarm!)

        // 4 pages per prayer * 5 prayers = 20 pages/day -> ceil(604 / 20) = 31 days
        XCTAssertEqual(vm.uiState.khatmaProgress?.dailyPages, 20)
        XCTAssertEqual(vm.uiState.khatmaProgress?.daysToComplete, 31)
    }
}
