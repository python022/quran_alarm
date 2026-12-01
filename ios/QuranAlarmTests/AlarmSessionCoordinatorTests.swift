import UserNotifications
import XCTest
@testable import QuranAlarm

private final class CoordinatorSpyScheduler: AlarmScheduler {
    var cancelledIds: [Int] = []
    var cancelledFollowUps: [Int] = []
    var rescheduledAlarms: [[AlarmItem]] = []
    var snoozedCalls: [(Int, Int64)] = []
    var escapeScheduledIds: [Int] = []
    var escapeCancelledIds: [Int] = []

    func schedule(_ alarm: AlarmItem) {}
    func scheduleSnooze(_ alarm: AlarmItem, triggerMillis: Int64) {
        snoozedCalls.append((alarm.id, triggerMillis))
    }
    func cancel(alarmId: Int) { cancelledIds.append(alarmId) }
    func cancelFollowUps(alarmId: Int) { cancelledFollowUps.append(alarmId) }
    func rescheduleAll(_ alarms: [AlarmItem]) { rescheduledAlarms.append(alarms) }
    func scheduleSessionEscapeReminders(_ alarm: AlarmItem) { escapeScheduledIds.append(alarm.id) }
    func cancelSessionEscapeReminders(alarmId: Int) { escapeCancelledIds.append(alarmId) }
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
            disableAudioOutput: true,
            registerSystemHooks: false
        )
    }

    override func tearDown() {
        coordinator.finishSession()
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testNotificationDismissSwipeDoesNotRingOrPlantDormantSessionAndBannerSnoozeFinishesSession() {
        let alarm = AlarmItem(id: 301, hour: 5, minute: 0, repeatDays: Set(1...7), isEnabled: true)
        repo.saveAlarm(alarm)

        // Swiping/clearing notification in Notification Center must be a complete no-op
        coordinator.handleNotificationResponse(
            actionIdentifier: UNNotificationDismissActionIdentifier,
            userInfo: ["alarmId": 301]
        )
        XCTAssertFalse(coordinator.isPresentingAlert)
        XCTAssertNil(sessionStore.loadSession(), "Swiping notification must NEVER plant a dormant RINGING session")

        // Tapping notification opens ringing session
        coordinator.handleNotificationResponse(
            actionIdentifier: UNNotificationDefaultActionIdentifier,
            userInfo: ["alarmId": 301]
        )
        XCTAssertTrue(coordinator.isPresentingAlert)
        XCTAssertEqual(coordinator.activeAlertViewModel?.uiState.stage, .ringing)

        // Tapping Snooze from banner while alert is open must schedule snooze AND finish/dismiss active session!
        coordinator.handleNotificationResponse(
            actionIdentifier: IOSAlarmSchedulerImpl.actionSnoozeIdentifier,
            userInfo: ["alarmId": 301]
        )
        XCTAssertEqual(scheduler.snoozedCalls.last?.0, 301)
        XCTAssertFalse(coordinator.isPresentingAlert, "Banner snooze must finish active alert session and silence audio")
        XCTAssertNil(sessionStore.loadSession())
    }

    func testAppActivationCatchesDueOneShotAtPlus8SecondsWithoutDisablingPrematurely() {
        let cal = AlarmItem.gregorianCalendar()
        let fireDate = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 5, minute: 0, second: 0))!
        let fireMillis = Int64((fireDate.timeIntervalSince1970 * 1000.0).rounded())

        let oneShot = AlarmItem(
            id: 404,
            hour: 5,
            minute: 0,
            repeatDays: [],
            isEnabled: true,
            explicitTriggerMillis: fireMillis
        )
        repo.saveAlarm(oneShot)

        // User opens app from icon at 05:00:08 (+8s)
        coordinator.handleAppDidBecomeActive(nowDate: fireDate.addingTimeInterval(8.0))

        XCTAssertTrue(coordinator.isPresentingAlert, "Opening app at +8s must catch due one-shot alarm")
        XCTAssertEqual(coordinator.activeAlertViewModel?.uiState.alarmId, 404)
        XCTAssertTrue(repo.getAlarmById(404)?.isEnabled ?? false, "One-shot alarm must remain enabled until Wird is completed")

        // Entering background during active real session schedules escape reminders and preserves session
        coordinator.handleAppDidEnterBackground()
        XCTAssertTrue(scheduler.escapeScheduledIds.contains(404))
        XCTAssertNotNil(sessionStore.loadSession())

        // Returning to active cancels escape reminders without disabling the active alarm
        coordinator.handleAppDidBecomeActive(nowDate: fireDate.addingTimeInterval(20.0))
        XCTAssertTrue(scheduler.escapeCancelledIds.contains(404))
        XCTAssertTrue(repo.getAlarmById(404)?.isEnabled ?? false)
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
        XCTAssertFalse(coordinator.isPresentingAlert)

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

        coordinator.finishSession()
        coordinator.checkForegroundDueAlarms(nowDate: nowDate.addingTimeInterval(1.0))
        XCTAssertTrue(coordinator.isPresentingAlert)
        XCTAssertEqual(coordinator.activeAlertViewModel?.uiState.alarmId, 2)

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
        coordinator.presentPreview(config: PreviewAlarmConfiguration(startPage: 10, pageCount: 2))
        XCTAssertTrue(coordinator.isPresentingAlert)
        coordinator.handleAppDidEnterBackground()
        XCTAssertFalse(coordinator.isPresentingAlert)

        repo.saveAlarm(
            AlarmItem(
                id: 77,
                hour: 5,
                minute: 0,
                isEnabled: true,
                label: "استئناف",
                targetPage: 4,
                startPage: 4,
                pageCount: 2
            )
        )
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

        // Time change disables expired one-shots outside the 95s grace window and clears expired snoozes
        let nowMillis: Int64 = 1_795_000_000_000
        let expiredOneShot = AlarmItem(
            id: 200,
            hour: 4,
            minute: 0,
            repeatDays: [],
            isEnabled: true,
            explicitTriggerMillis: nowMillis - 120_000
        )
        let activeRepeatingWithExpiredSnooze = AlarmItem(
            id: 201,
            hour: 6,
            minute: 0,
            repeatDays: [1, 3],
            isEnabled: true,
            snoozeTriggerMillis: nowMillis - 120_000
        )
        repo.saveAlarms([expiredOneShot, activeRepeatingWithExpiredSnooze])

        coordinator.rescheduleAllActiveAlarmsOnTimeChange(nowMillis: nowMillis)

        XCTAssertFalse(repo.getAlarmById(200)?.isEnabled ?? true)
        XCTAssertNil(repo.getAlarmById(201)?.snoozeTriggerMillis)
        XCTAssertEqual(scheduler.rescheduledAlarms.last?.map(\.id), [201])
    }

    func testRestoreActiveSessionClearsOrphanedSessionWhenBackingAlarmDeleted() {
        // Persist a session whose backing alarm (id 888) does not exist in repository
        sessionStore.saveSession(
            PersistedAlarmSession(
                active: true,
                stage: AlarmSessionStore.stageMushafReading,
                alarmId: 888,
                label: "منبه محذوف",
                startPage: 1,
                pageCount: 1,
                volumeLevel: 80,
                isVibrate: false,
                soundUri: nil,
                wirdSurahNumber: nil,
                startAyah: nil,
                dailyAyahCount: nil
            )
        )
        coordinator.restoreActiveSessionIfNeeded()
        XCTAssertFalse(coordinator.isPresentingAlert, "Orphaned session must not lock user into alert screen")
        XCTAssertNil(sessionStore.loadSession(), "Orphaned session must be cleared from store")
    }

    func testEscapeReminderTapAfterAppTerminationPreservesMushafReadingStage() {
        let alarm = AlarmItem(id: 91, hour: 5, minute: 0, isEnabled: true, label: "ورد الفجر", targetPage: 3, startPage: 3, pageCount: 2)
        repo.saveAlarm(alarm)
        sessionStore.saveSession(
            PersistedAlarmSession(
                active: true,
                stage: AlarmSessionStore.stageMushafReading,
                alarmId: 91,
                label: "ورد الفجر",
                startPage: 3,
                pageCount: 2,
                volumeLevel: 80,
                isVibrate: false,
                soundUri: nil,
                wirdSurahNumber: nil,
                startAyah: nil,
                dailyAyahCount: nil
            )
        )

        // App was killed in background -> isPresentingAlert is false when user taps escape reminder
        XCTAssertFalse(coordinator.isPresentingAlert)
        coordinator.handleNotificationResponse(
            actionIdentifier: UNNotificationDefaultActionIdentifier,
            userInfo: ["alarmId": 91]
        )

        XCTAssertTrue(coordinator.isPresentingAlert)
        XCTAssertEqual(
            coordinator.activeAlertViewModel?.uiState.stage,
            .mushafReading,
            "Tapping escape reminder after background kill must resume .mushafReading without re-ringing"
        )
        coordinator.finishSession()
    }

    func testCheckForegroundDueAlarmsCatchesRepeatingAlarmAcrossMidnight() {
        let cal = AlarmItem.gregorianCalendar()
        // Monday 2026-11-30 is weekday 2 (Sunday=1, Monday=2); Tuesday 2026-12-01 00:00:30 is 90s after Mon 23:59:00
        let tuesdayAfterMidnight = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 0, minute: 0, second: 30))!
        let mondayWeekday = cal.component(.weekday, from: cal.date(byAdding: .day, value: -1, to: tuesdayAfterMidnight)!)

        let mondayLateAlarm = AlarmItem(
            id: 95,
            hour: 23,
            minute: 59,
            repeatDays: [mondayWeekday],
            isEnabled: true,
            label: "ورد الليل"
        )
        repo.saveAlarm(mondayLateAlarm)

        coordinator.checkForegroundDueAlarms(
            nowDate: tuesdayAfterMidnight,
            catchUpWindowMillis: IOSAlarmSchedulerImpl.postTriggerWindowMillis
        )

        XCTAssertTrue(coordinator.isPresentingAlert, "Repeating 23:59 alarm must be caught at 00:00:30 within 95s window")
        XCTAssertEqual(coordinator.activeAlertViewModel?.uiState.alarmId, 95)
        coordinator.finishSession()
    }
}
