import XCTest
@testable import QuranAlarm

private final class SpyAlarmScheduler: AlarmScheduler {
    var scheduledIds: [Int] = []
    var cancelledIds: [Int] = []
    var cancelledFollowUpIds: [Int] = []
    var snoozedIds: [Int] = []

    func schedule(_ alarm: AlarmItem) {
        scheduledIds.append(alarm.id)
    }

    func scheduleSnooze(_ alarm: AlarmItem, triggerMillis: Int64) {
        snoozedIds.append(alarm.id)
    }

    func cancel(alarmId: Int) {
        cancelledIds.append(alarmId)
    }

    func cancelFollowUps(alarmId: Int) {
        cancelledFollowUpIds.append(alarmId)
    }

    func rescheduleAll(_ alarms: [AlarmItem]) {}
}

@MainActor
final class AlarmAlertViewModelTests: XCTestCase {

    func testStrictWirdGuardRejectsDirectJumpAndLocksDismissUntilAllLinesRead() async {
        let suiteName = "test.alert.vm.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let repo = AlarmRepositoryImpl(userDefaults: defaults)
        let scheduler = SpyAlarmScheduler()
        let initialAlarm = AlarmItem(
            id: 7,
            hour: 5,
            minute: 0,
            repeatDays: [AlarmItem.sunday],
            isEnabled: true,
            startPage: 1,
            pageCount: 2,
            isSequential: true
        )
        repo.saveAlarm(initialAlarm)

        let db = AyahInfoDatabase(bundle: .main)
        defer { db.close() }
        let boundsRepo = AyahInfoLineBoundsRepositoryImpl(database: db)

        var silenced = false
        let vm = AlarmAlertViewModel(
            lineBoundsRepository: boundsRepo,
            pageManager: nil,
            alarmRepository: repo,
            alarmScheduler: scheduler,
            progressStore: AlarmSessionStore(userDefaults: defaults),
            onSilenceAudio: { silenced = true }
        )

        await vm.initializeAndLoadSyncForTesting(
            alarmId: 7,
            alarmLabel: "الفجر",
            rawStartPage: 1,
            rawPageCount: 2
        )

        XCTAssertEqual(vm.uiState.stage, .ringing)
        XCTAssertFalse(vm.uiState.isDismissEnabled)
        XCTAssertEqual(vm.uiState.wirdPages, [1, 2])
        XCTAssertEqual(vm.uiState.activeLine, 2) // Page 1 line 1 is SURAH_HEADER

        vm.startReadingWird()
        XCTAssertTrue(silenced)
        XCTAssertEqual(vm.uiState.stage, .mushafReading)
        XCTAssertEqual(scheduler.cancelledFollowUpIds, [7])
        XCTAssertFalse(vm.uiState.isDismissEnabled)

        // Direct jump to last line must be rejected by default (allowDirectJump = false)
        vm.onLineClicked(vm.uiState.lastReadableLineOnPage)
        XCTAssertEqual(vm.uiState.activeLine, 2)
        XCTAssertFalse(vm.uiState.completedPages.contains(1))

        // Complete page 1 sequentially (lines 2..8)
        for line in 3...8 {
            vm.onLineClicked(line)
        }
        XCTAssertTrue(vm.uiState.completedPages.contains(1))
        XCTAssertFalse(vm.uiState.isDismissEnabled, "Page 2 still unread; dismiss must remain locked")

        // Advance to page 2 (line 1 is SURAH_HEADER -> first readable is line 2 BASMALAH)
        vm.goToNextPage()
        await vm.awaitPendingPageLoad()
        XCTAssertEqual(vm.uiState.currentPage, 2)
        XCTAssertEqual(vm.uiState.activeLine, 2)
        XCTAssertFalse(vm.uiState.isDismissEnabled)

        // Attempting a single tap jump to last line on Page 2 must NOT unlock dismiss
        let lastOnPage2 = vm.uiState.lastReadableLineOnPage
        vm.onLineClicked(lastOnPage2)
        XCTAssertEqual(vm.uiState.activeLine, 2)
        XCTAssertFalse(vm.uiState.isWirdCompleted)
        XCTAssertFalse(vm.uiState.isDismissEnabled)

        // Step sequentially through remaining readable lines on Page 2
        for line in 3...lastOnPage2 {
            vm.onLineClicked(line)
        }
        XCTAssertTrue(vm.uiState.isWirdCompleted)
        XCTAssertTrue(vm.uiState.isDismissEnabled)

        let completedExpectation = expectation(description: "completeWird finishes")
        vm.completeWird {
            completedExpectation.fulfill()
        }
        await fulfillment(of: [completedExpectation], timeout: 2.0)

        let updatedAlarm = repo.getAlarmById(7)
        XCTAssertEqual(updatedAlarm?.startPage, 3)
        XCTAssertTrue(updatedAlarm?.isEnabled ?? false)
        XCTAssertEqual(scheduler.scheduledIds, [7])
    }

    func testOneShotCompleteWirdCancelsRemainingCascadeNotifications() async {
        let suiteName = "test.alert.oneshot.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let repo = AlarmRepositoryImpl(userDefaults: defaults)
        let scheduler = SpyAlarmScheduler()
        let oneShot = AlarmItem(
            id: 19,
            hour: 5,
            minute: 0,
            repeatDays: [],
            isEnabled: true,
            startPage: 1,
            pageCount: 1,
            isSequential: false
        )
        repo.saveAlarm(oneShot)

        let db = AyahInfoDatabase(bundle: .main)
        defer { db.close() }
        let boundsRepo = AyahInfoLineBoundsRepositoryImpl(database: db)

        let vm = AlarmAlertViewModel(
            lineBoundsRepository: boundsRepo,
            pageManager: nil,
            alarmRepository: repo,
            alarmScheduler: scheduler,
            progressStore: AlarmSessionStore(userDefaults: defaults)
        )

        await vm.initializeAndLoadSyncForTesting(
            alarmId: 19,
            alarmLabel: "منبه",
            rawStartPage: 1,
            rawPageCount: 1
        )
        vm.startReadingWird()
        for line in 3...vm.uiState.lastReadableLineOnPage {
            vm.onLineClicked(line)
        }
        XCTAssertTrue(vm.uiState.isDismissEnabled)

        let exp = expectation(description: "one-shot completeWird")
        vm.completeWird { exp.fulfill() }
        await fulfillment(of: [exp], timeout: 2.0)

        XCTAssertTrue(scheduler.cancelledIds.contains(19))
        XCTAssertFalse(repo.getAlarmById(19)?.isEnabled ?? true)
    }

    func testStartReadingWirdDuringInitializeDoesNotRevertToRinging() async {
        let suiteName = "test.alert.race.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let repo = AlarmRepositoryImpl(userDefaults: defaults)
        let scheduler = SpyAlarmScheduler()
        let db = AyahInfoDatabase(bundle: .main)
        defer { db.close() }
        let boundsRepo = AyahInfoLineBoundsRepositoryImpl(database: db)

        let vm = AlarmAlertViewModel(
            lineBoundsRepository: boundsRepo,
            pageManager: nil,
            alarmRepository: repo,
            alarmScheduler: scheduler,
            progressStore: AlarmSessionStore(userDefaults: defaults)
        )

        // Start initialize asynchronously, then immediately tap Start Reading before initialize completes
        vm.initialize(
            alarmId: 21,
            alarmLabel: "الفجر",
            rawStartPage: 1,
            rawPageCount: 1,
            wirdSurahNumber: 67,
            startAyah: 1,
            dailyAyahCount: 5
        )
        vm.startReadingWird()
        XCTAssertEqual(vm.uiState.stage, .mushafReading)

        await vm.awaitPendingPageLoad()
        // Wait briefly for initializeTask to settle if still running
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(vm.uiState.stage, .mushafReading, "Stage must stay .mushafReading and never revert to .ringing")
    }

    func testNonSequentialRepeatingAlarmClearsSnoozeOnCompleteWird() async {
        let suiteName = "test.alert.fixed.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let repo = AlarmRepositoryImpl(userDefaults: defaults)
        let scheduler = SpyAlarmScheduler()
        let snoozeTs = AlarmItem.currentMillis() + 300_000
        let fixedMulk = AlarmItem(
            id: 22,
            hour: 22,
            minute: 0,
            repeatDays: [AlarmItem.sunday, AlarmItem.monday],
            isEnabled: true,
            startPage: 1,
            pageCount: 1,
            snoozeTriggerMillis: snoozeTs,
            isSequential: false
        )
        repo.saveAlarm(fixedMulk)

        let db = AyahInfoDatabase(bundle: .main)
        defer { db.close() }
        let vm = AlarmAlertViewModel(
            lineBoundsRepository: AyahInfoLineBoundsRepositoryImpl(database: db),
            pageManager: nil,
            alarmRepository: repo,
            alarmScheduler: scheduler,
            progressStore: AlarmSessionStore(userDefaults: defaults)
        )

        await vm.initializeAndLoadSyncForTesting(alarmId: 22, alarmLabel: "الملك", rawStartPage: 1, rawPageCount: 1)
        vm.startReadingWird()
        for line in 3...vm.uiState.lastReadableLineOnPage {
            vm.onLineClicked(line)
        }

        let exp = expectation(description: "fixed completeWird")
        vm.completeWird { exp.fulfill() }
        await fulfillment(of: [exp], timeout: 2.0)

        let updated = repo.getAlarmById(22)
        XCTAssertNotNil(updated)
        XCTAssertEqual(updated?.startPage, 1)
        XCTAssertNil(updated?.snoozeTriggerMillis, "Fixed repeating alarm must clear stale snooze on completion")
        XCTAssertTrue(updated?.isEnabled ?? false)
    }

    func testPreviewModeSnoozeDoesNotPersistOrSchedule() async {
        let suiteName = "test.alert.preview.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let repo = AlarmRepositoryImpl(userDefaults: defaults)
        let scheduler = SpyAlarmScheduler()
        let db = AyahInfoDatabase(bundle: .main)
        defer { db.close() }
        let vm = AlarmAlertViewModel(
            lineBoundsRepository: AyahInfoLineBoundsRepositoryImpl(database: db),
            pageManager: nil,
            alarmRepository: repo,
            alarmScheduler: scheduler,
            progressStore: AlarmSessionStore(userDefaults: defaults)
        )

        await vm.initializeAndLoadSyncForTesting(
            alarmId: AlarmSessionCoordinator.previewAlarmId,
            alarmLabel: "معاينة",
            rawStartPage: 1,
            rawPageCount: 1
        )
        var exited = false
        vm.emergencyExitOnError { exited = true }
        XCTAssertTrue(exited)
        XCTAssertTrue(repo.getAllAlarms().isEmpty)
        XCTAssertTrue(scheduler.snoozedIds.isEmpty)
    }

    func testCustomSoundStorageResolvesContainerIndependentAndMigratedLegacyURIs() throws {
        let tmpBase = FileManager.default.temporaryDirectory.appendingPathComponent("custom_sound_test_\(UUID().uuidString)")
        let customDir = tmpBase.appendingPathComponent(CustomSoundStorage.customSoundsDirName, isDirectory: true)
        try FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpBase) }

        let soundFile = customDir.appendingPathComponent("alarm_sound_test123.m4a")
        try Data([0x01, 0x02, 0x03]).write(to: soundFile)

        // 1. Container-independent custom_sound:// URI
        let resolvedStable = CustomSoundStorage.resolveSafeCustomSoundURL(
            uriString: "custom_sound://alarm_sound_test123.m4a",
            customSoundsDirOverride: customDir
        )
        XCTAssertEqual(resolvedStable?.lastPathComponent, "alarm_sound_test123.m4a")

        // 2. Legacy file:// URI with a different container UUID (simulated app update)
        let legacyOldContainerURI = "file:///var/mobile/Containers/Data/Application/OLD-UUID-1111/Library/Application%20Support/custom_sounds/alarm_sound_test123.m4a"
        let resolvedMigrated = CustomSoundStorage.resolveSafeCustomSoundURL(
            uriString: legacyOldContainerURI,
            customSoundsDirOverride: customDir
        )
        XCTAssertEqual(resolvedMigrated?.lastPathComponent, "alarm_sound_test123.m4a")

        // 3. Path traversal must be rejected
        XCTAssertNil(
            CustomSoundStorage.resolveSafeCustomSoundURL(
                uriString: "custom_sound://../secret.txt",
                customSoundsDirOverride: customDir
            )
        )
    }

    func testAlarmRepositoryLossyDecodePreservesValidAlarmsWhenOneEntryCorrupted() throws {
        let suiteName = "test.repo.lossy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let validAlarm = AlarmItem(id: 42, hour: 5, minute: 30, label: "الفجر", startPage: 10, pageCount: 2)
        let validData = try JSONEncoder().encode(validAlarm)
        let validJSON = String(data: validData, encoding: .utf8)!
        let mixedJSON = "[\(validJSON), {\"id\": \"corrupted_not_an_int\"}]"
        defaults.set(mixedJSON.data(using: .utf8), forKey: "quran_alarms_v1")

        let repo = AlarmRepositoryImpl(userDefaults: defaults)
        let loaded = repo.getAllAlarms()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.id, 42)
        XCTAssertEqual(loaded.first?.label, "الفجر")
    }
}
