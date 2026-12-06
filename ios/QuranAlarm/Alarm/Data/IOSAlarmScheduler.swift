import Foundation
import UserNotifications

public protocol UserNotificationCentering: AnyObject {
    func setNotificationCategories(_ categories: Set<UNNotificationCategory>)
    func requestAuthorization(options: UNAuthorizationOptions, completionHandler: @escaping (Bool, Error?) -> Void)
    func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: ((Error?) -> Void)?)
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
}

extension UNUserNotificationCenter: UserNotificationCentering {}

public protocol AlarmScheduler {
    func schedule(_ alarm: AlarmItem)
    func scheduleSnooze(_ alarm: AlarmItem, triggerMillis: Int64)
    func cancel(alarmId: Int)
    func cancelFollowUps(alarmId: Int)
    func rescheduleAll(_ alarms: [AlarmItem])
}

/// iOS UNUserNotificationCenter alarm scheduler using Time-Sensitive notifications,
/// deterministic synchronous cancellation, snooze-safe repeating preservation, and a strict <= 60 request budget.
public final class IOSAlarmSchedulerImpl: AlarmScheduler {
    public static let categoryIdentifier = "QURAN_ALARM_CATEGORY"
    public static let actionStartWirdIdentifier = "START_WIRD_ACTION"
    public static let actionSnoozeIdentifier = "SNOOZE_ACTION"
    /// Apple caps pending local notifications at 64 per app; reserve 4 headroom slots.
    public static let maxNotificationBudget = 60
    public static let followUpOffsetsSeconds = [30, 60, 90]
    public static let postTriggerWindowMillis: Int64 = 95_000

    private static let knownIdsStorageKey = "quran_alarm_known_scheduled_ids_v1"

    private let center: UserNotificationCentering
    private let isUITestMode: Bool
    private let activeAlarmsProvider: (() -> [AlarmItem])?
    private let nowProvider: () -> Date
    private let userDefaults: UserDefaults
    private let lock = NSLock()
    private var knownScheduledAlarmIds = Set<Int>()

    private static func defaultUITestMode() -> Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-UITestMode")
        #else
        return false
        #endif
    }

    public init(
        center: UserNotificationCentering = UNUserNotificationCenter.current(),
        isUITestMode: Bool? = nil,
        activeAlarmsProvider: (() -> [AlarmItem])? = nil,
        nowProvider: @escaping () -> Date = { Date() },
        userDefaults: UserDefaults = .standard
    ) {
        self.center = center
        self.isUITestMode = isUITestMode ?? Self.defaultUITestMode()
        self.activeAlarmsProvider = activeAlarmsProvider
        self.nowProvider = nowProvider
        self.userDefaults = userDefaults
        if let saved = userDefaults.array(forKey: Self.knownIdsStorageKey) as? [Int] {
            self.knownScheduledAlarmIds = Set(saved)
        }
    }

    private func persistKnownIdsLocked() {
        userDefaults.set(Array(knownScheduledAlarmIds), forKey: Self.knownIdsStorageKey)
    }

    public static func notificationIdentifier(alarmId: Int, tag: String) -> String {
        "quran_alarm_\(alarmId)_\(tag)"
    }

    public static func followUpIdentifiers(for alarmId: Int) -> [String] {
        var tags: [String] = []
        tags.reserveCapacity(400)
        let prefixes = [""] + (0..<AlarmItem.maxDailyTimes).map { "s\($0)_" }
        for index in 1...3 {
            tags.append("snooze_\(index)")
            for prefix in prefixes {
                tags.append("\(prefix)oneshot_\(index)")
                tags.append("\(prefix)repeat_daily_f\(index)")
                tags.append("\(prefix)repeat_next_\(index)")
                for weekday in 1...7 {
                    tags.append("\(prefix)repeat_d\(weekday)_f\(index)")
                    tags.append("\(prefix)repeat_next_d\(weekday)_\(index)")
                }
            }
        }
        return tags.map { notificationIdentifier(alarmId: alarmId, tag: $0) }
    }

    public static func allIdentifiers(for alarmId: Int) -> [String] {
        var tags: [String] = ["snooze_0"]
        let prefixes = [""] + (0..<AlarmItem.maxDailyTimes).map { "s\($0)_" }
        for prefix in prefixes {
            tags.append("\(prefix)oneshot_0")
            tags.append("\(prefix)repeat_daily_0")
            for weekday in 1...7 {
                tags.append("\(prefix)repeat_d\(weekday)")
            }
        }
        let primaryIds = tags.map { notificationIdentifier(alarmId: alarmId, tag: $0) }
        return primaryIds + followUpIdentifiers(for: alarmId)
    }

    public func registerCategories() {
        guard !isUITestMode else { return }
        let startAction = UNNotificationAction(
            identifier: Self.actionStartWirdIdentifier,
            title: "بدء قراءة الورد",
            options: [.foreground]
        )
        let snoozeAction = UNNotificationAction(
            identifier: Self.actionSnoozeIdentifier,
            title: "تأجيل 5 دقائق",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryIdentifier,
            actions: [startAction, snoozeAction],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        center.setNotificationCategories([category])
    }

    public func requestAuthorizationIfNeeded(completion: ((Bool) -> Void)? = nil) {
        guard !isUITestMode else {
            completion?(true)
            return
        }
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async {
                completion?(granted)
            }
        }
    }

    public func schedule(_ alarm: AlarmItem) {
        cancel(alarmId: alarm.id)
        guard alarm.isEnabled, !isUITestMode else { return }

        if let active = activeAlarmsProvider?() {
            var merged = active.filter { $0.id != alarm.id }
            merged.append(alarm)
            rescheduleAll(merged)
        } else {
            applyBudgetedSchedule(alarms: [alarm], snoozeOverrides: [:])
        }
    }

    public func scheduleSnooze(_ alarm: AlarmItem, triggerMillis: Int64) {
        cancel(alarmId: alarm.id)
        guard !isUITestMode else { return }

        let snoozedAlarm = alarm.copyWith(isEnabled: true, snoozeTriggerMillis: .some(triggerMillis))
        if let active = activeAlarmsProvider?() {
            var merged = active.filter { $0.id != alarm.id }
            merged.append(snoozedAlarm)
            rescheduleAllInternal(merged, snoozeOverrides: [alarm.id: triggerMillis])
        } else {
            applyBudgetedSchedule(alarms: [snoozedAlarm], snoozeOverrides: [alarm.id: triggerMillis])
        }
    }

    public func cancel(alarmId: Int) {
        guard !isUITestMode else { return }
        lock.lock()
        knownScheduledAlarmIds.remove(alarmId)
        persistKnownIdsLocked()
        lock.unlock()
        let ids = Self.allIdentifiers(for: alarmId)
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    public func cancelFollowUps(alarmId: Int) {
        guard !isUITestMode else { return }
        center.removePendingNotificationRequests(withIdentifiers: Self.followUpIdentifiers(for: alarmId))
        center.removeDeliveredNotifications(withIdentifiers: Self.allIdentifiers(for: alarmId))
    }

    public func rescheduleAll(_ alarms: [AlarmItem]) {
        rescheduleAllInternal(alarms, snoozeOverrides: [:])
    }

    private func rescheduleAllInternal(_ alarms: [AlarmItem], snoozeOverrides: [Int: Int64]) {
        guard !isUITestMode else { return }

        lock.lock()
        var idsToClear = knownScheduledAlarmIds
        var nextKnownIds = Set<Int>()
        for alarm in alarms {
            idsToClear.insert(alarm.id)
            if alarm.isEnabled {
                nextKnownIds.insert(alarm.id)
            }
        }
        knownScheduledAlarmIds = nextKnownIds
        persistKnownIdsLocked()
        lock.unlock()

        for alarmId in idsToClear {
            let ids = Self.allIdentifiers(for: alarmId)
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }

        let enabled = alarms.filter(\.isEnabled)
        guard !enabled.isEmpty else { return }
        applyBudgetedSchedule(alarms: enabled, snoozeOverrides: snoozeOverrides)
    }

    private func applyBudgetedSchedule(alarms: [AlarmItem], snoozeOverrides: [Int: Int64]) {
        let nowDate = nowProvider()
        let nowMillis = Int64((nowDate.timeIntervalSince1970 * 1000.0).rounded())
        let cal = AlarmItem.gregorianCalendar()

        let sorted = alarms
            .filter(\.isEnabled)
            .sorted {
                $0.getEffectiveNextTriggerMillis(fromMillis: nowMillis)
                    < $1.getEffectiveNextTriggerMillis(fromMillis: nowMillis)
            }

        lock.lock()
        for alarm in sorted {
            knownScheduledAlarmIds.insert(alarm.id)
        }
        persistKnownIdsLocked()
        lock.unlock()

        var remainingBudget = Self.maxNotificationBudget
        var plannedFollowUpsByAlarm: [(alarm: AlarmItem, tiers: [[UNNotificationRequest]])] = []

        // Pass 1: Schedule every alarm's primary trigger(s) and snooze primary trigger first.
        for alarm in sorted {
            let snoozeMillis = snoozeOverrides[alarm.id] ?? alarm.snoozeTriggerMillis
            let hasActiveSnooze = snoozeMillis.map { $0 > nowMillis } ?? false
            let primaries = buildPrimaryRequests(
                for: alarm,
                snoozeMillis: hasActiveSnooze ? snoozeMillis : nil,
                nowMillis: nowMillis,
                calendar: cal
            )
            for request in primaries {
                guard remainingBudget > 0 else { break }
                center.add(request, withCompletionHandler: nil)
                remainingBudget -= 1
            }

            let tiers = buildFollowUpTiers(
                for: alarm,
                snoozeMillis: hasActiveSnooze ? snoozeMillis : nil,
                nowDate: nowDate,
                nowMillis: nowMillis,
                calendar: cal
            )
            plannedFollowUpsByAlarm.append((alarm, tiers))
        }

        // Pass 2: Distribute follow-up reminders (+30s, then +60s, then +90s) within remaining budget.
        for tierIdx in 0..<Self.followUpOffsetsSeconds.count {
            guard remainingBudget > 0 else { break }
            for entry in plannedFollowUpsByAlarm {
                guard tierIdx < entry.tiers.count else { continue }
                let tierRequests = entry.tiers[tierIdx]
                guard !tierRequests.isEmpty, tierRequests.count <= remainingBudget else { continue }
                for request in tierRequests {
                    center.add(request, withCompletionHandler: nil)
                }
                remainingBudget -= tierRequests.count
            }
        }
    }

    private func buildPrimaryRequests(
        for alarm: AlarmItem,
        snoozeMillis: Int64?,
        nowMillis: Int64,
        calendar: Calendar
    ) -> [UNNotificationRequest] {
        var requests: [UNNotificationRequest] = []
        let slots = alarm.enabledDailyTimes
        let useSlotPrefix = slots.count > 1

        if let snoozeMillis {
            requests.append(
                makeOneShotRequest(
                    alarm: alarm,
                    triggerMillis: snoozeMillis,
                    tag: "snooze_0",
                    followUpIndex: 0,
                    slot: nil,
                    calendar: calendar
                )
            )
        }

        if alarm.repeatDays.isEmpty {
            if !alarm.isOneShotExpired(nowMillis: nowMillis) {
                let oneShotTriggers = upcomingOneShotTriggers(alarm: alarm, slots: slots, nowMillis: nowMillis, calendar: calendar)
                for (slotIdx, slot, triggerMillis) in oneShotTriggers {
                    let prefix = useSlotPrefix ? "s\(slotIdx)_" : ""
                    requests.append(
                        makeOneShotRequest(
                            alarm: alarm,
                            triggerMillis: triggerMillis,
                            tag: "\(prefix)oneshot_0",
                            followUpIndex: 0,
                            slot: slot,
                            calendar: calendar
                        )
                    )
                }
            }
        } else if alarm.repeatDays.count == 7 {
            for (slotIdx, slot) in slots.enumerated() {
                let prefix = useSlotPrefix ? "s\(slotIdx)_" : ""
                var comps = DateComponents()
                comps.calendar = calendar
                comps.hour = slot.hour
                comps.minute = slot.minute
                comps.second = 0
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                let content = buildContent(for: alarm, followUpIndex: 0, slot: slot)
                let id = Self.notificationIdentifier(alarmId: alarm.id, tag: "\(prefix)repeat_daily_0")
                requests.append(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            }
        } else {
            for (slotIdx, slot) in slots.enumerated() {
                let prefix = useSlotPrefix ? "s\(slotIdx)_" : ""
                for weekday in alarm.repeatDays.sorted() {
                    var comps = DateComponents()
                    comps.calendar = calendar
                    comps.weekday = weekday
                    comps.hour = slot.hour
                    comps.minute = slot.minute
                    comps.second = 0
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                    let content = buildContent(for: alarm, followUpIndex: 0, slot: slot)
                    let id = Self.notificationIdentifier(alarmId: alarm.id, tag: "\(prefix)repeat_d\(weekday)")
                    requests.append(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                }
            }
        }

        return requests
    }

    private func buildFollowUpTiers(
        for alarm: AlarmItem,
        snoozeMillis: Int64?,
        nowDate: Date,
        nowMillis: Int64,
        calendar: Calendar
    ) -> [[UNNotificationRequest]] {
        var tiers: [[UNNotificationRequest]] = [[], [], []]
        let slots = alarm.enabledDailyTimes
        let useSlotPrefix = slots.count > 1
        let oneShotTriggers: [(Int, DailyAlarmTime, Int64)] = (alarm.repeatDays.isEmpty && !alarm.isOneShotExpired(nowMillis: nowMillis))
            ? upcomingOneShotTriggers(alarm: alarm, slots: slots, nowMillis: nowMillis, calendar: calendar)
            : []

        for (idx, offset) in Self.followUpOffsetsSeconds.enumerated() {
            let followUpIndex = idx + 1
            var tierRequests: [UNNotificationRequest] = []

            if let snoozeMillis {
                tierRequests.append(
                    makeOneShotRequest(
                        alarm: alarm,
                        triggerMillis: snoozeMillis + Int64(offset) * 1000,
                        tag: "snooze_\(followUpIndex)",
                        followUpIndex: followUpIndex,
                        slot: nil,
                        calendar: calendar
                    )
                )
            }

            if !oneShotTriggers.isEmpty {
                for (slotIdx, slot, baseMillis) in oneShotTriggers {
                    let prefix = useSlotPrefix ? "s\(slotIdx)_" : ""
                    tierRequests.append(
                        makeOneShotRequest(
                            alarm: alarm,
                            triggerMillis: baseMillis + Int64(offset) * 1000,
                            tag: "\(prefix)oneshot_\(followUpIndex)",
                            followUpIndex: followUpIndex,
                            slot: slot,
                            calendar: calendar
                        )
                    )
                }
            } else if !alarm.repeatDays.isEmpty {
                for (slotIdx, slot) in slots.enumerated() {
                    let prefix = useSlotPrefix ? "s\(slotIdx)_" : ""
                    let recentOcc = recentSlotOccurrence(
                        slot: slot,
                        repeatDays: alarm.repeatDays,
                        nowDate: nowDate,
                        nowMillis: nowMillis,
                        calendar: calendar
                    )
                    let offsetStillUpcomingToday = recentOcc.map { occ in
                        (occ.baseMillis + Int64(offset) * 1000) > nowMillis
                    } ?? false

                    if alarm.repeatDays.count == 7 {
                        let singleSlotAlarm = AlarmItem(
                            id: alarm.id,
                            hour: slot.hour,
                            minute: slot.minute,
                            repeatDays: alarm.repeatDays,
                            isEnabled: true
                        )
                        if offsetStillUpcomingToday {
                            let nextSlotMillis = singleSlotAlarm.getNextTriggerMillis(fromMillis: nowMillis)
                            tierRequests.append(
                                makeOneShotRequest(
                                    alarm: alarm,
                                    triggerMillis: nextSlotMillis + Int64(offset) * 1000,
                                    tag: "\(prefix)repeat_next_\(followUpIndex)",
                                    followUpIndex: followUpIndex,
                                    slot: slot,
                                    calendar: calendar
                                )
                            )
                        } else {
                            let comps = shiftedClockComponents(
                                weekday: nil,
                                hour: slot.hour,
                                minute: slot.minute,
                                offsetSeconds: offset,
                                targetCalendar: calendar
                            )
                            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                            let content = buildContent(for: alarm, followUpIndex: followUpIndex, slot: slot)
                            let id = Self.notificationIdentifier(alarmId: alarm.id, tag: "\(prefix)repeat_daily_f\(followUpIndex)")
                            tierRequests.append(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                        }
                    } else {
                        for weekday in alarm.repeatDays.sorted() {
                            if offsetStillUpcomingToday, let occ = recentOcc, occ.weekday == weekday {
                                if let nextForDay = nextOccurrenceMillis(
                                    forWeekday: weekday,
                                    hour: slot.hour,
                                    minute: slot.minute,
                                    afterMillis: nowMillis + Int64(offset) * 1000,
                                    calendar: calendar
                                ) {
                                    let nextTag = useSlotPrefix
                                        ? "\(prefix)repeat_next_d\(weekday)_\(followUpIndex)"
                                        : "repeat_next_\(followUpIndex)"
                                    tierRequests.append(
                                        makeOneShotRequest(
                                            alarm: alarm,
                                            triggerMillis: nextForDay + Int64(offset) * 1000,
                                            tag: nextTag,
                                            followUpIndex: followUpIndex,
                                            slot: slot,
                                            calendar: calendar
                                        )
                                    )
                                }
                            } else {
                                let comps = shiftedClockComponents(
                                    weekday: weekday,
                                    hour: slot.hour,
                                    minute: slot.minute,
                                    offsetSeconds: offset,
                                    targetCalendar: calendar
                                )
                                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                                let content = buildContent(for: alarm, followUpIndex: followUpIndex, slot: slot)
                                let id = Self.notificationIdentifier(alarmId: alarm.id, tag: "\(prefix)repeat_d\(weekday)_f\(followUpIndex)")
                                tierRequests.append(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                            }
                        }
                    }
                }
            }

            tiers[idx] = tierRequests
        }

        return tiers
    }

    private func upcomingOneShotTriggers(
        alarm: AlarmItem,
        slots: [DailyAlarmTime],
        nowMillis: Int64,
        calendar: Calendar
    ) -> [(Int, DailyAlarmTime, Int64)] {
        if slots.count <= 1 {
            let slot = slots.first ?? DailyAlarmTime(hour: alarm.hour, minute: alarm.minute)
            return [(0, slot, alarm.getNextTriggerMillis(fromMillis: nowMillis))]
        }
        let firstTriggerMillis = alarm.getNextTriggerMillis(fromMillis: nowMillis)
        let cycleDate = Date(timeIntervalSince1970: Double(firstTriggerMillis) / 1000.0)
        let dayComps = calendar.dateComponents([.year, .month, .day], from: cycleDate)
        var results: [(Int, DailyAlarmTime, Int64)] = []
        for (slotIdx, slot) in slots.enumerated() {
            var comps = DateComponents()
            comps.year = dayComps.year
            comps.month = dayComps.month
            comps.day = dayComps.day
            comps.hour = slot.hour
            comps.minute = slot.minute
            comps.second = 0
            if let fireDate = calendar.date(from: comps) {
                let fireMillis = Int64((fireDate.timeIntervalSince1970 * 1000.0).rounded())
                if fireMillis > nowMillis {
                    results.append((slotIdx, slot, fireMillis))
                }
            }
        }
        if results.isEmpty {
            results.append((0, slots[0], firstTriggerMillis))
        }
        return results
    }

    private func recentSlotOccurrence(
        slot: DailyAlarmTime,
        repeatDays: Set<Int>,
        nowDate: Date,
        nowMillis: Int64,
        calendar: Calendar
    ) -> (baseMillis: Int64, weekday: Int)? {
        guard !repeatDays.isEmpty else { return nil }
        // Check both today and yesterday to properly handle 23:59 -> 00:00 midnight rollover.
        for dayOffset in [0, -1] {
            guard let refDate = calendar.date(byAdding: .day, value: dayOffset, to: nowDate) else { continue }
            let comps = calendar.dateComponents([.year, .month, .day, .weekday], from: refDate)
            guard let weekday = comps.weekday, repeatDays.contains(weekday) else { continue }
            var baseComps = DateComponents()
            baseComps.year = comps.year
            baseComps.month = comps.month
            baseComps.day = comps.day
            baseComps.hour = slot.hour
            baseComps.minute = slot.minute
            baseComps.second = 0
            guard let baseDate = calendar.date(from: baseComps) else { continue }
            let baseMillis = Int64((baseDate.timeIntervalSince1970 * 1000.0).rounded())
            let delta = nowMillis - baseMillis
            if delta >= 0 && delta < Self.postTriggerWindowMillis {
                return (baseMillis, weekday)
            }
        }
        return nil
    }

    private func nextOccurrenceMillis(
        forWeekday weekday: Int,
        hour: Int,
        minute: Int,
        afterMillis: Int64,
        calendar: Calendar
    ) -> Int64? {
        let afterDate = Date(timeIntervalSince1970: Double(afterMillis) / 1000.0)
        for dayOffset in 1...8 {
            guard let candidateDate = calendar.date(byAdding: .day, value: dayOffset, to: afterDate) else { continue }
            var comps = calendar.dateComponents([.year, .month, .day, .weekday], from: candidateDate)
            guard comps.weekday == weekday else { continue }
            comps.hour = hour
            comps.minute = minute
            comps.second = 0
            if let fireDate = calendar.date(from: comps) {
                let fireMillis = Int64((fireDate.timeIntervalSince1970 * 1000.0).rounded())
                if fireMillis > afterMillis {
                    return fireMillis
                }
            }
        }
        return nil
    }

    private func shiftedClockComponents(
        weekday: Int?,
        hour: Int,
        minute: Int,
        offsetSeconds: Int,
        targetCalendar: Calendar
    ) -> DateComponents {
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let refWeekday = min(max(weekday ?? 1, 1), 7)
        // 2026-01-04 is Sunday (weekday = 1) in Gregorian calendar.
        var refComps = DateComponents()
        refComps.year = 2026
        refComps.month = 1
        refComps.day = 3 + refWeekday
        refComps.hour = hour
        refComps.minute = minute
        refComps.second = 0

        let baseDate = utcCal.date(from: refComps) ?? Date(timeIntervalSince1970: 0)
        let shiftedDate = baseDate.addingTimeInterval(TimeInterval(offsetSeconds))
        let extracted = utcCal.dateComponents([.weekday, .hour, .minute, .second], from: shiftedDate)

        var result = DateComponents()
        result.calendar = targetCalendar
        if weekday != nil {
            result.weekday = extracted.weekday
        }
        result.hour = extracted.hour
        result.minute = extracted.minute
        result.second = extracted.second
        return result
    }

    private func makeOneShotRequest(
        alarm: AlarmItem,
        triggerMillis: Int64,
        tag: String,
        followUpIndex: Int,
        slot: DailyAlarmTime?,
        calendar: Calendar
    ) -> UNNotificationRequest {
        let fireDate = Date(timeIntervalSince1970: Double(triggerMillis) / 1000.0)
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let content = buildContent(for: alarm, followUpIndex: followUpIndex, slot: slot)
        let id = Self.notificationIdentifier(alarmId: alarm.id, tag: tag)
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }

    private func buildContent(
        for alarm: AlarmItem,
        followUpIndex: Int,
        slot: DailyAlarmTime?
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        let resolvedTitle = alarm.displayLabel(for: slot)
        content.title = resolvedTitle
        content.body = followUpIndex == 0
            ? "حان موعد الورد القرآني: \(AlarmUiFormatters.formatWirdCardSummary(alarm))"
            : "تذكير بإكمال الورد القرآني: \(AlarmUiFormatters.formatWirdCardSummary(alarm))"
        content.sound = AlarmSoundPresets.notificationSound(for: alarm.soundUri)
        content.categoryIdentifier = Self.categoryIdentifier
        content.interruptionLevel = .timeSensitive

        var info: [String: Any] = [
            "alarmId": alarm.id,
            "alarmLabel": resolvedTitle,
            "startPage": alarm.startPage,
            "pageCount": alarm.pageCount,
            "volumeLevel": alarm.volumeLevel,
            "isVibrate": alarm.isVibrationEnabled
        ]
        if let soundUri = alarm.soundUri {
            info["soundUri"] = soundUri
        }
        if let surah = alarm.wirdSurahNumber {
            info["wirdSurahNumber"] = surah
        }
        if let startAyah = alarm.startAyah {
            info["startAyah"] = startAyah
        }
        if let dailyAyahs = alarm.dailyAyahCount {
            info["dailyAyahCount"] = dailyAyahs
        }
        content.userInfo = info
        return content
    }
}

public final class NoOpAlarmScheduler: AlarmScheduler {
    public init() {}
    public func schedule(_ alarm: AlarmItem) {}
    public func scheduleSnooze(_ alarm: AlarmItem, triggerMillis: Int64) {}
    public func cancel(alarmId: Int) {}
    public func cancelFollowUps(alarmId: Int) {}
    public func rescheduleAll(_ alarms: [AlarmItem]) {}
}
