import UserNotifications
import XCTest
@testable import QuranAlarm

private final class CoordinatorSpyScheduler: AlarmScheduler {
    var cancelledIds: [Int] = []
    var cancelledFollowUps: [Int] = []
    var rescheduledAlarms: [[AlarmItem]] = []
    var snoozedCalls: [(Int, Int64)] = []

    func schedule(_ alarm: AlarmItem) {}
    func scheduleSnooze(_ alarm: AlarmItem, triggerMillis: Int64) {
        snoozedCalls.append((alarm.id, triggerMillis))
    }
    func cancel(alarmId: Int) { cancelledIds.append(alarmId) }
    func cancelFollowUps(alarmId: Int) { cancelledFollowUps.append(alarmId) }
    func rescheduleAll(_ alarms: [AlarmItem]) { rescheduledAlarms.append(alarms) }
}

@MainActor
final class AlarmSessionCoordinatorTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var repo: AlarmRepositoryImpl!
    private var sessionStore: AlarmSessionStore!
    private var scheduler: CoordinatorSpyScheduler!
    private var coordinator: AlarmSessionCoordinator!

    override func setUp() {
        super.setUp()
        suiteName = "test.coordinator.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        repo = AlarmRepositoryImpl(userDefaults: defaults)
        sessionStore = AlarmSessionStore(userDefaults: defaults)
        scheduler = CoordinatorSpyScheduler()
        coordinator = AlarmSessionCoordinator(
            repository: repo,
            scheduler: scheduler,
            sessionStore: sessionStore,
            pageManager: nil,
            lineBoundsRepository: AyahInfoLineBoundsRepositoryImpl(database: AyahInfoDatabase(bundle: .main)),
            audioManager: SmartAlarmAudioManager(),
            isUITestMode: false,
            registerSystemHooks: false
        )
    }

    override func tearDown() {
        coordinator.finishSession()
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testForegroundMonitorDoesNotFireTomorrowOneShotInSameMinute() {
        let cal = AlarmItem.gregorianCalendar()
        let nowDate = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 5, minute: 30, second: 2))!
        let tomorrowDate = cal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 5, minute: 30, second: 0))!
        let tomorrowMillis = Int64((tomorrowDate.timeIntervalSince1970 * 1000.0).rounded())

        let oneShotTomorrow = AlarmItem(
            id: 101,
            hour: 5,
            minute: 30,
            repeatDays: [],
            isEnabled: true,
            explicitTriggerMillis: tomorrowMillis
        )
        repo.saveAlarm(oneShotTomorrow)

        coordinator.checkForegroundDueAlarms(nowDate: nowDate)
        XCTAssertFalse(coordinator.isPresentingAlert, "Tomorrow's one-shot alarm must NOT fire during today's 05:30 minute")

        // When tomorrow actually arrives, it fires cleanly once
        coordinator.checkForegroundDueAlarms(nowDate: tomorrowDate.addingTimeInterval(2.0))
        XCTAssertTrue(coordinator.isPresentingAlert)
        XCTAssertEqual(coordinator.activeAlertViewModel?.uiState.alarmId, 101)
    }

    func testForegroundMonitorDeduplicatesTwoAlarmsInSameMinute() {
        let cal = AlarmItem.gregorianCalendar()
        let nowDate = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 6, minute: 0, second: 2))!
        let a1 = AlarmItem(id: 1, hour: 6, minute: 0, repeatDays: Set(1...7), isEnabled: true)
        let a2 = AlarmItem(id: 2, hour: 6, minute: 0, repeatDays: Set(1...7), isEnabled: true)
        repo.saveAlarms([a1, a2])

        coordinator.checkForegroundDueAlarms(nowDate: nowDate)
        XCTAssertTrue(coordinator.isPresentingAlert)
        XCTAssertEqual(coordinator.activeAlertViewModel?.uiState.alarmId, 1)

        // Finish first alarm session within the same 5s window -> second alarm triggers, first is deduplicated
        coordinator.finishSession()
        coordinator.checkForegroundDueAlarms(nowDate: nowDate.addingTimeInterval(1.0))
        XCTAssertTrue(coordinator.isPresentingAlert)
        XCTAssertEqual(coordinator.activeAlertViewModel?.uiState.alarmId, 2)

        // Finish second -> neither re-fires in same minute
        coordinator.finishSession()
        coordinator.checkForegroundDueAlarms(nowDate: nowDate.addingTimeInterval(2.0))
        XCTAssertFalse(coordinator.isPresentingAlert)
    }

    func testWillPresentSuppressesSoundDuringReadingAndDisabledAlarms() async {
        let alarm = AlarmItem(id: 55, hour: 5, minute: 0, repeatDays: [1], isEnabled: true)
        repo.saveAlarm(alarm)

        coordinator.presentAlarmSession(alarm: alarm, initialStage: .mushafReading, playAudio: false)
        XCTAssertTrue(coordinator.isPresentingAlert)
        XCTAssertTrue(scheduler.cancelledFollowUps.contains(55))

        var deliveredOptions: UNNotificationPresentationOptions?
        let exp1 = expectation(description: "willPresent while reading")
        coordinator.handleWillPresentNotification(userInfo: ["alarmId": 55]) { opts in
            deliveredOptions = opts
            exp1.fulfill()
        }
        await fulfillment(of: [exp1], timeout: 1.0)
        XCTAssertEqual(deliveredOptions, [])

        // Another alarm arriving while reading must never play .sound over recitation
        let otherAlarm = AlarmItem(id: 56, hour: 5, minute: 1, repeatDays: [1], isEnabled: true)
        repo.saveAlarm(otherAlarm)
        let exp2 = expectation(description: "willPresent secondary")
        coordinator.handleWillPresentNotification(userInfo: ["alarmId": 56]) { opts in
            deliveredOptions = opts
            exp2.fulfill()
        }
        await fulfillment(of: [exp2], timeout: 1.0)
        XCTAssertEqual(deliveredOptions, [.banner])

        coordinator.finishSession()

        // Disabled alarm must suppress completely and cancel
        repo.saveAlarm(alarm.copyWith(isEnabled: false))
        let exp3 = expectation(description: "willPresent disabled")
        coordinator.handleWillPresentNotification(userInfo: ["alarmId": 55]) { opts in
            deliveredOptions = opts
            exp3.fulfill()
        }
        await fulfillment(of: [exp3], timeout: 1.0)
        XCTAssertEqual(deliveredOptions, [])
        XCTAssertTrue(scheduler.cancelledIds.contains(55))
    }

    func testRestoreSessionBackgroundPreviewStopAndTimeChangeReschedule() {
        // Preview stops immediately on entering background
        coordinator.presentPreview(config: PreviewAlarmConfiguration(startPage: 10, pageCount: 2))
        XCTAssertTrue(coordinator.isPresentingAlert)
        coordinator.handleAppDidEnterBackground()
        XCTAssertFalse(coordinator.isPresentingAlert)

        // Real session restores cleanly from store
        sessionStore.saveSession(
            PersistedAlarmSession(
                active: true,
                stage: AlarmSessionStore.stageMushafReading,
                alarmId: 77,
                label: "استئناف",
                startPage: 4,
                pageCount: 2,
                volumeLevel: 80,
                isVibrate: true,
                soundUri: nil,
                wirdSurahNumber: nil,
                startAyah: nil,
                dailyAyahCount: nil
            )
        )
        coordinator.restoreActiveSessionIfNeeded()
        XCTAssertTrue(coordinator.isPresentingAlert)
        XCTAssertTrue(scheduler.cancelledFollowUps.contains(77))
        coordinator.finishSession()

        // Time change disables expired one-shots, clears expired snoozes, and reschedules active alarms
        let nowMillis: Int64 = 1_795_000_000_000
        let expiredOneShot = AlarmItem(
            id: 200,
            hour: 4,
            minute: 0,
            repeatDays: [],
            isEnabled: true,
            explicitTriggerMillis: nowMillis - 60_000
        )
        let activeRepeatingWithExpiredSnooze = AlarmItem(
            id: 201,
            hour: 6,
            minute: 0,
            repeatDays: [1, 3],
            isEnabled: true,
            snoozeTriggerMillis: nowMillis - 10_000
        )
        repo.saveAlarms([expiredOneShot, activeRepeatingWithExpiredSnooze])

        coordinator.rescheduleAllActiveAlarmsOnTimeChange(nowMillis: nowMillis)

        XCTAssertFalse(repo.getAlarmById(200)?.isEnabled ?? true)
        XCTAssertNil(repo.getAlarmById(201)?.snoozeTriggerMillis)
        XCTAssertEqual(scheduler.rescheduledAlarms.last?.map(\.id), [201])
    }
}
