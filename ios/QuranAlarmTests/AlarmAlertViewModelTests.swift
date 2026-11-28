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
}
