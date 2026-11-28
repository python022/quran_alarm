import UserNotifications
import XCTest
@testable import QuranAlarm

private final class MockUserNotificationCenter: UserNotificationCentering {
    var pendingRequests: [String: UNNotificationRequest] = [:]
    var deliveredIdentifiersRemoved: [[String]] = []
    var operations: [String] = []
    var categories: Set<UNNotificationCategory> = []

    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        self.categories = categories
    }

    func requestAuthorization(options: UNAuthorizationOptions, completionHandler: @escaping (Bool, Error?) -> Void) {
        completionHandler(true, nil)
    }

    func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: ((Error?) -> Void)?) {
        operations.append("add:\(request.identifier)")
        pendingRequests[request.identifier] = request
        completionHandler?(nil)
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        operations.append("removePending:\(identifiers.count)")
        for id in identifiers {
            pendingRequests.removeValue(forKey: id)
        }
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        deliveredIdentifiersRemoved.append(identifiers)
    }
}

final class IOSAlarmSchedulerTests: XCTestCase {

    func testScheduleAndSnoozeCancelDeterministicallyBeforeAdding() {
        let center = MockUserNotificationCenter()
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let scheduler = IOSAlarmSchedulerImpl(center: center, isUITestMode: false, nowProvider: { now })

        let oneShot = AlarmItem(
            id: 42,
            hour: 5,
            minute: 30,
            repeatDays: [],
            isEnabled: true,
            explicitTriggerMillis: Int64(now.timeIntervalSince1970 * 1000) + 3_600_000
        )
        scheduler.schedule(oneShot)

        XCTAssertTrue(center.operations.first?.hasPrefix("removePending:") ?? false)
        XCTAssertNotNil(center.pendingRequests["quran_alarm_42_oneshot_0"])
        XCTAssertNotNil(center.pendingRequests["quran_alarm_42_oneshot_1"])
        XCTAssertNotNil(center.pendingRequests["quran_alarm_42_oneshot_2"])
        XCTAssertNotNil(center.pendingRequests["quran_alarm_42_oneshot_3"])
        XCTAssertEqual(center.pendingRequests.count, 4)

        // Rescheduling must synchronously clear old ones and retain new requests without race loss
        scheduler.schedule(oneShot)
        XCTAssertNotNil(center.pendingRequests["quran_alarm_42_oneshot_0"])
        XCTAssertEqual(center.pendingRequests.count, 4)
    }

    func testScheduleSnoozeOnRepeatingAlarmPreservesWeeklyTriggers() {
        let center = MockUserNotificationCenter()
        let cal = AlarmItem.gregorianCalendar()
        var comps = DateComponents(year: 2026, month: 11, day: 28, hour: 5, minute: 0, second: 15)
        comps.calendar = cal
        let now = cal.date(from: comps)!
        let scheduler = IOSAlarmSchedulerImpl(center: center, isUITestMode: false, nowProvider: { now })

        let repeating = AlarmItem(
            id: 9,
            hour: 5,
            minute: 0,
            repeatDays: [AlarmItem.monday, AlarmItem.friday],
            isEnabled: true
        )
        let snoozeTrigger = Int64(now.timeIntervalSince1970 * 1000) + 5 * 60_000
        scheduler.scheduleSnooze(repeating, triggerMillis: snoozeTrigger)

        XCTAssertNotNil(center.pendingRequests["quran_alarm_9_snooze_0"])
        XCTAssertNotNil(center.pendingRequests["quran_alarm_9_snooze_1"])
        XCTAssertNotNil(center.pendingRequests["quran_alarm_9_repeat_d\(AlarmItem.monday)"])
        XCTAssertNotNil(center.pendingRequests["quran_alarm_9_repeat_d\(AlarmItem.friday)"])
    }

    func testCancelFollowUpsRemovesFollowUpsWhileKeepingPrimaryRepeatingTriggers() {
        let center = MockUserNotificationCenter()
        // Outside 95s window: 04:00
        let cal = AlarmItem.gregorianCalendar()
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 4, minute: 0, second: 0))!
        let scheduler = IOSAlarmSchedulerImpl(center: center, isUITestMode: false, nowProvider: { now })

        let dailyAlarm = AlarmItem(
            id: 11,
            hour: 5,
            minute: 0,
            repeatDays: Set(1...7),
            isEnabled: true
        )
        scheduler.schedule(dailyAlarm)
        XCTAssertNotNil(center.pendingRequests["quran_alarm_11_repeat_daily_0"])
        XCTAssertNotNil(center.pendingRequests["quran_alarm_11_repeat_daily_f1"])

        scheduler.cancelFollowUps(alarmId: 11)
        XCTAssertNotNil(center.pendingRequests["quran_alarm_11_repeat_daily_0"])
        XCTAssertNil(center.pendingRequests["quran_alarm_11_repeat_daily_f1"])
        XCTAssertNil(center.pendingRequests["quran_alarm_11_repeat_daily_f2"])
        XCTAssertNil(center.pendingRequests["quran_alarm_11_repeat_daily_f3"])
        XCTAssertFalse(center.deliveredIdentifiersRemoved.isEmpty)
    }

    func testPostTrigger95SecondWindowSchedulesTomorrowNonRepeatingFollowUps() {
        let center = MockUserNotificationCenter()
        let cal = AlarmItem.gregorianCalendar()
        // 25 seconds after 05:00 on Saturday Nov 28, 2026
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 5, minute: 0, second: 25))!
        let scheduler = IOSAlarmSchedulerImpl(center: center, isUITestMode: false, nowProvider: { now })

        let dailyAlarm = AlarmItem(
            id: 15,
            hour: 5,
            minute: 0,
            repeatDays: Set(1...7),
            isEnabled: true
        )
        scheduler.schedule(dailyAlarm)

        XCTAssertNotNil(center.pendingRequests["quran_alarm_15_repeat_daily_0"])
        XCTAssertNil(center.pendingRequests["quran_alarm_15_repeat_daily_f1"])
        let nextFollowUp = center.pendingRequests["quran_alarm_15_repeat_next_1"]
        XCTAssertNotNil(nextFollowUp)
        let trigger = nextFollowUp?.trigger as? UNCalendarNotificationTrigger
        XCTAssertEqual(trigger?.repeats, false)
        XCTAssertEqual(trigger?.dateComponents.day, 29)
    }

    func testRescheduleAllEnforces60NotificationBudgetAcrossManyAlarms() {
        let center = MockUserNotificationCenter()
        let cal = AlarmItem.gregorianCalendar()
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 3, minute: 0, second: 0))!
        let scheduler = IOSAlarmSchedulerImpl(center: center, isUITestMode: false, nowProvider: { now })

        var alarms: [AlarmItem] = []
        // 12 alarms with 5 weekdays each -> 60 primary slots + follow-ups would exceed 64 without budget
        for idx in 1...12 {
            alarms.append(
                AlarmItem(
                    id: idx,
                    hour: (4 + idx) % 24,
                    minute: 0,
                    repeatDays: [1, 2, 3, 4, 5],
                    isEnabled: true
                )
            )
        }
        // Plus 2 daily alarms (7 days -> 1 slot each)
        alarms.append(AlarmItem(id: 99, hour: 5, minute: 15, repeatDays: Set(1...7), isEnabled: true))
        alarms.append(AlarmItem(id: 100, hour: 21, minute: 0, repeatDays: Set(1...7), isEnabled: true))

        scheduler.rescheduleAll(alarms)
        XCTAssertLessThanOrEqual(center.pendingRequests.count, IOSAlarmSchedulerImpl.maxNotificationBudget)
        XCTAssertNotNil(center.pendingRequests["quran_alarm_99_repeat_daily_0"])
        XCTAssertNotNil(center.pendingRequests["quran_alarm_100_repeat_daily_0"])
    }
}
