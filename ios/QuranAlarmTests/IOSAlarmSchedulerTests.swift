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

    func testCancelFollowUpsRemovesFollowUpsAndEscapeRemindersWhileKeepingPrimaryRepeatingTriggers() {
        let center = MockUserNotificationCenter()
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
        scheduler.scheduleSessionEscapeReminders(dailyAlarm)
        XCTAssertNotNil(center.pendingRequests["quran_alarm_11_repeat_daily_0"])
        XCTAssertNotNil(center.pendingRequests["quran_alarm_11_repeat_daily_f1"])
        XCTAssertNotNil(center.pendingRequests["quran_alarm_11_escape_1"])

        scheduler.cancelFollowUps(alarmId: 11)
        XCTAssertNotNil(center.pendingRequests["quran_alarm_11_repeat_daily_0"])
        XCTAssertNil(center.pendingRequests["quran_alarm_11_repeat_daily_f1"])
        XCTAssertNil(center.pendingRequests["quran_alarm_11_repeat_daily_f2"])
        XCTAssertNil(center.pendingRequests["quran_alarm_11_repeat_daily_f3"])
        XCTAssertNil(center.pendingRequests["quran_alarm_11_escape_1"])
        XCTAssertFalse(center.deliveredIdentifiersRemoved.isEmpty)
    }

    func testPostTrigger95SecondWindowPreservesDay2AndDay3PlusFollowUpsAndElapsedOffsetsRepeatImmediately() {
        let center = MockUserNotificationCenter()
        let cal = AlarmItem.gregorianCalendar()
        // 45 seconds after 05:00 on Nov 28, 2026 -> +30s has ALREADY elapsed today, while +60s and +90s are still pending
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 5, minute: 0, second: 45))!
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

        // +30s already passed at 05:00:30 -> must immediately schedule permanent repeats:true trigger!
        let f1Repeat = center.pendingRequests["quran_alarm_15_repeat_daily_f1"]?.trigger as? UNCalendarNotificationTrigger
        XCTAssertEqual(f1Repeat?.repeats, true)

        // +60s is still 15s ahead today -> schedules Day 2 (Nov 29) AND Day 3 (Nov 30) multi-day bridge!
        let day2Trigger = center.pendingRequests["quran_alarm_15_repeat_next_2"]?.trigger as? UNCalendarNotificationTrigger
        XCTAssertEqual(day2Trigger?.repeats, false)
        XCTAssertEqual(day2Trigger?.dateComponents.day, 29)

        let day3Trigger = center.pendingRequests["quran_alarm_15_repeat_upcoming_2_f2"]?.trigger as? UNCalendarNotificationTrigger
        XCTAssertNotNil(day3Trigger, "Day 3 follow-up must also be scheduled so follow-ups do not vanish on Day 3")
        XCTAssertEqual(day3Trigger?.repeats, false)
        XCTAssertEqual(day3Trigger?.dateComponents.day, 30)
    }

    func testRescheduleAllEnforces60BudgetUsesSingleOccurrenceFallbackAndReportsOverflow() {
        let center = MockUserNotificationCenter()
        let cal = AlarmItem.gregorianCalendar()
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 3, minute: 0, second: 0))!
        let scheduler = IOSAlarmSchedulerImpl(center: center, isUITestMode: false, nowProvider: { now })

        // 11 alarms × 6 days = 66 weekly slots -> all 11 alarms must STILL get scheduled via 1-slot fallback!
        var elevenAlarms: [AlarmItem] = []
        for idx in 1...11 {
            elevenAlarms.append(
                AlarmItem(
                    id: idx,
                    hour: (4 + idx) % 24,
                    minute: 0,
                    repeatDays: [1, 2, 3, 4, 5, 6],
                    isEnabled: true
                )
            )
        }
        scheduler.rescheduleAll(elevenAlarms)
        XCTAssertLessThanOrEqual(center.pendingRequests.count, IOSAlarmSchedulerImpl.maxNotificationBudget)
        XCTAssertEqual(scheduler.lastBudgetReport.scheduledAlarmIds.count, 11, "All 11 alarms must receive at least next-occurrence triggers")
        XCTAssertFalse(scheduler.lastBudgetReport.hasUnscheduledAlarms)

        // 62 daily alarms (> 60 max budget) -> reports overflow in lastBudgetReport
        let sixtyTwoAlarms = (1...62).map { idx in
            AlarmItem(id: idx, hour: idx % 24, minute: idx % 60, repeatDays: Set(1...7), isEnabled: true)
        }
        scheduler.rescheduleAll(sixtyTwoAlarms)
        XCTAssertEqual(center.pendingRequests.count, IOSAlarmSchedulerImpl.maxNotificationBudget)
        XCTAssertTrue(scheduler.lastBudgetReport.hasUnscheduledAlarms)
        XCTAssertEqual(scheduler.lastBudgetReport.unscheduledAlarmIds.count, 2)
    }

    func testEscapeRemindersUseTimeIntervalTriggersAndSofterReadingCadence() {
        let center = MockUserNotificationCenter()
        let scheduler = IOSAlarmSchedulerImpl(center: center, isUITestMode: false)
        let alarm = AlarmItem(id: 33, hour: 5, minute: 0, isEnabled: true)

        scheduler.scheduleSessionEscapeReminders(alarm, isReadingStage: false)
        XCTAssertEqual(center.pendingRequests.count, IOSAlarmSchedulerImpl.escapeReminderOffsetsSeconds.count)
        let firstRingingTrigger = center.pendingRequests["quran_alarm_33_escape_1"]?.trigger as? UNTimeIntervalNotificationTrigger
        XCTAssertNotNil(firstRingingTrigger, "Escape reminders must use UNTimeIntervalNotificationTrigger for DST/clock safety")
        XCTAssertEqual(firstRingingTrigger?.timeInterval, TimeInterval(IOSAlarmSchedulerImpl.escapeReminderOffsetsSeconds[0]))

        scheduler.scheduleSessionEscapeReminders(alarm, isReadingStage: true)
        XCTAssertEqual(center.pendingRequests.count, IOSAlarmSchedulerImpl.readingEscapeReminderOffsetsSeconds.count)
        let firstReadingTrigger = center.pendingRequests["quran_alarm_33_escape_1"]?.trigger as? UNTimeIntervalNotificationTrigger
        XCTAssertEqual(firstReadingTrigger?.timeInterval, TimeInterval(IOSAlarmSchedulerImpl.readingEscapeReminderOffsetsSeconds[0]))
    }
}
