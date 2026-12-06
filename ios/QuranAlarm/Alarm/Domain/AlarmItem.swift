import Foundation

public enum AlarmValidationError: Error, Equatable {
    case negativeId
    case invalidHour
    case invalidMinute
    case invalidTargetPage
    case invalidStartPage
    case invalidPageCount
    case invalidVolumeLevel
    case invalidRepeatDays
    case invalidSurahNumber
    case invalidStartAyah
    case invalidDailyAyahCount
    case tooManyDailyTimes
}

public struct DailyAlarmTime: Codable, Equatable, Hashable {
    public static let maxSlotLabelLength = 30

    public let hour: Int
    public let minute: Int
    public let isEnabled: Bool
    public let label: String?

    public init(hour: Int, minute: Int, isEnabled: Bool = true, label: String? = nil) {
        self.hour = hour
        self.minute = minute
        self.isEnabled = isEnabled
        self.label = label
    }

    public var minutesOfDay: Int {
        hour * 60 + minute
    }

    public func sanitized() -> DailyAlarmTime {
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanLabel = trimmed.isEmpty ? nil : String(trimmed.prefix(Self.maxSlotLabelLength))
        return DailyAlarmTime(
            hour: min(max(hour, 0), 23),
            minute: min(max(minute, 0), 59),
            isEnabled: isEnabled,
            label: cleanLabel
        )
    }
}

public enum DailySchedulePreset: String, CaseIterable, Identifiable {
    case fivePrayers = "FIVE_PRAYERS"
    case morningEvening = "MORNING_EVENING"
    case threePeriods = "THREE_PERIODS"

    public var id: String { rawValue }

    public var titleArabic: String {
        switch self {
        case .fivePrayers: return "مع الصلوات الخمس"
        case .morningEvening: return "صباحاً ومساءً"
        case .threePeriods: return "3 مواقيت يومياً"
        }
    }

    public var slots: [DailyAlarmTime] {
        switch self {
        case .fivePrayers:
            return [
                DailyAlarmTime(hour: 5, minute: 0, isEnabled: true, label: "الفجر"),
                DailyAlarmTime(hour: 12, minute: 15, isEnabled: true, label: "الظهر"),
                DailyAlarmTime(hour: 15, minute: 30, isEnabled: true, label: "العصر"),
                DailyAlarmTime(hour: 18, minute: 0, isEnabled: true, label: "المغرب"),
                DailyAlarmTime(hour: 19, minute: 30, isEnabled: true, label: "العشاء")
            ]
        case .morningEvening:
            return [
                DailyAlarmTime(hour: 6, minute: 0, isEnabled: true, label: "الصباح"),
                DailyAlarmTime(hour: 20, minute: 0, isEnabled: true, label: "المساء")
            ]
        case .threePeriods:
            return [
                DailyAlarmTime(hour: 7, minute: 0, isEnabled: true, label: "الصباح"),
                DailyAlarmTime(hour: 14, minute: 0, isEnabled: true, label: "الظهيرة"),
                DailyAlarmTime(hour: 21, minute: 0, isEnabled: true, label: "المساء")
            ]
        }
    }
}

/// Immutable domain model representing a Quran Alarm with customizable Wird progression and audio settings.
/// Weekday constants match Gregorian Calendar.weekday (1 = Sunday ... 7 = Saturday) and Android Calendar constants.
public struct AlarmItem: Codable, Identifiable, Equatable {
    public static let maxLabelLength = 100
    public static let maxDailyTimes = 12

    public static let sunday = 1
    public static let monday = 2
    public static let tuesday = 3
    public static let wednesday = 4
    public static let thursday = 5
    public static let friday = 6
    public static let saturday = 7

    public let id: Int
    public let hour: Int
    public let minute: Int
    public let repeatDays: Set<Int>
    public let isEnabled: Bool
    public let isVibrationEnabled: Bool
    public let label: String
    public let targetPage: Int
    public let startPage: Int
    public let pageCount: Int
    public let volumeLevel: Int
    public let soundUri: String?
    public let explicitTriggerMillis: Int64?
    public let snoozeTriggerMillis: Int64?
    public let isSequential: Bool
    public let soundTitle: String?
    public let wirdSurahNumber: Int?
    public let startAyah: Int?
    public let dailyAyahCount: Int?
    public let dailyTimes: [DailyAlarmTime]

    private enum CodingKeys: String, CodingKey {
        case id, hour, minute, repeatDays, isEnabled, isVibrationEnabled, label
        case targetPage, startPage, pageCount, volumeLevel, soundUri
        case explicitTriggerMillis, snoozeTriggerMillis, isSequential, soundTitle
        case wirdSurahNumber, startAyah, dailyAyahCount, dailyTimes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedTarget = try c.decode(Int.self, forKey: .targetPage)
        self.id = try c.decode(Int.self, forKey: .id)
        self.hour = try c.decode(Int.self, forKey: .hour)
        self.minute = try c.decode(Int.self, forKey: .minute)
        self.repeatDays = try c.decodeIfPresent(Set<Int>.self, forKey: .repeatDays) ?? []
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.isVibrationEnabled = try c.decodeIfPresent(Bool.self, forKey: .isVibrationEnabled) ?? true
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? "ورد القرآن الكريم"
        self.targetPage = decodedTarget
        self.startPage = try c.decodeIfPresent(Int.self, forKey: .startPage) ?? decodedTarget
        self.pageCount = try c.decodeIfPresent(Int.self, forKey: .pageCount) ?? 5
        self.volumeLevel = try c.decodeIfPresent(Int.self, forKey: .volumeLevel) ?? 100
        self.soundUri = try c.decodeIfPresent(String.self, forKey: .soundUri)
        self.explicitTriggerMillis = try c.decodeIfPresent(Int64.self, forKey: .explicitTriggerMillis)
        self.snoozeTriggerMillis = try c.decodeIfPresent(Int64.self, forKey: .snoozeTriggerMillis)
        self.isSequential = try c.decodeIfPresent(Bool.self, forKey: .isSequential) ?? true
        self.soundTitle = try c.decodeIfPresent(String.self, forKey: .soundTitle)
        self.wirdSurahNumber = try c.decodeIfPresent(Int.self, forKey: .wirdSurahNumber)
        self.startAyah = try c.decodeIfPresent(Int.self, forKey: .startAyah)
        self.dailyAyahCount = try c.decodeIfPresent(Int.self, forKey: .dailyAyahCount)
        self.dailyTimes = try c.decodeIfPresent([DailyAlarmTime].self, forKey: .dailyTimes) ?? []
    }

    public init(
        id: Int,
        hour: Int,
        minute: Int,
        repeatDays: Set<Int> = [],
        isEnabled: Bool = true,
        isVibrationEnabled: Bool = true,
        label: String = "ورد القرآن الكريم",
        targetPage: Int = 1,
        startPage: Int? = nil,
        pageCount: Int = 5,
        volumeLevel: Int = 100,
        soundUri: String? = nil,
        explicitTriggerMillis: Int64? = nil,
        snoozeTriggerMillis: Int64? = nil,
        isSequential: Bool = true,
        soundTitle: String? = nil,
        wirdSurahNumber: Int? = nil,
        startAyah: Int? = nil,
        dailyAyahCount: Int? = nil,
        dailyTimes: [DailyAlarmTime] = []
    ) {
        self.id = id
        self.hour = hour
        self.minute = minute
        self.repeatDays = repeatDays
        self.isEnabled = isEnabled
        self.isVibrationEnabled = isVibrationEnabled
        self.label = label
        self.targetPage = targetPage
        self.startPage = startPage ?? targetPage
        self.pageCount = pageCount
        self.volumeLevel = volumeLevel
        self.soundUri = soundUri
        self.explicitTriggerMillis = explicitTriggerMillis
        self.snoozeTriggerMillis = snoozeTriggerMillis
        self.isSequential = isSequential
        self.soundTitle = soundTitle
        self.wirdSurahNumber = wirdSurahNumber
        self.startAyah = startAyah
        self.dailyAyahCount = dailyAyahCount
        self.dailyTimes = dailyTimes
    }

    public static func normalizeDailyTimes(_ slots: [DailyAlarmTime]) -> [DailyAlarmTime] {
        guard !slots.isEmpty else { return [] }
        var orderedKeys: [Int] = []
        var byMinute: [Int: DailyAlarmTime] = [:]
        for raw in slots.sorted(by: { $0.minutesOfDay < $1.minutesOfDay }) {
            let clean = raw.sanitized()
            if let existing = byMinute[clean.minutesOfDay] {
                if !existing.isEnabled && clean.isEnabled {
                    byMinute[clean.minutesOfDay] = clean
                } else if existing.label == nil, let lbl = clean.label {
                    byMinute[clean.minutesOfDay] = DailyAlarmTime(
                        hour: existing.hour,
                        minute: existing.minute,
                        isEnabled: existing.isEnabled,
                        label: lbl
                    )
                }
            } else {
                orderedKeys.append(clean.minutesOfDay)
                byMinute[clean.minutesOfDay] = clean
            }
        }
        return Array(orderedKeys.prefix(maxDailyTimes)).compactMap { byMinute[$0] }
    }

    /// Validating factory matching Android AlarmItem init preconditions.
    public static func validated(
        id: Int,
        hour: Int,
        minute: Int,
        repeatDays: Set<Int> = [],
        isEnabled: Bool = true,
        isVibrationEnabled: Bool = true,
        label: String = "ورد القرآن الكريم",
        targetPage: Int = 1,
        startPage: Int? = nil,
        pageCount: Int = 5,
        volumeLevel: Int = 100,
        soundUri: String? = nil,
        explicitTriggerMillis: Int64? = nil,
        snoozeTriggerMillis: Int64? = nil,
        isSequential: Bool = true,
        soundTitle: String? = nil,
        wirdSurahNumber: Int? = nil,
        startAyah: Int? = nil,
        dailyAyahCount: Int? = nil,
        dailyTimes: [DailyAlarmTime] = []
    ) throws -> AlarmItem {
        let resolvedStartPage = startPage ?? targetPage
        guard id >= 0 else { throw AlarmValidationError.negativeId }
        guard (0...23).contains(hour) else { throw AlarmValidationError.invalidHour }
        guard (0...59).contains(minute) else { throw AlarmValidationError.invalidMinute }
        guard (1...604).contains(targetPage) else { throw AlarmValidationError.invalidTargetPage }
        guard (1...604).contains(resolvedStartPage) else { throw AlarmValidationError.invalidStartPage }
        guard (1...604).contains(pageCount) else { throw AlarmValidationError.invalidPageCount }
        guard (1...100).contains(volumeLevel) else { throw AlarmValidationError.invalidVolumeLevel }
        guard repeatDays.allSatisfy({ (1...7).contains($0) }) else { throw AlarmValidationError.invalidRepeatDays }
        guard dailyTimes.count <= maxDailyTimes else { throw AlarmValidationError.tooManyDailyTimes }
        for slot in dailyTimes {
            guard (0...23).contains(slot.hour) else { throw AlarmValidationError.invalidHour }
            guard (0...59).contains(slot.minute) else { throw AlarmValidationError.invalidMinute }
        }

        if let surahNum = wirdSurahNumber {
            guard (1...QuranStructure.totalSurahs).contains(surahNum) else {
                throw AlarmValidationError.invalidSurahNumber
            }
            let maxAyahs = QuranStructure.getSurahByNumber(surahNum).ayahCount
            if let sAyah = startAyah, !(1...maxAyahs).contains(sAyah) {
                throw AlarmValidationError.invalidStartAyah
            }
            if let dAyah = dailyAyahCount, !(1...maxAyahs).contains(dAyah) {
                throw AlarmValidationError.invalidDailyAyahCount
            }
        }

        return AlarmItem(
            id: id,
            hour: hour,
            minute: minute,
            repeatDays: repeatDays,
            isEnabled: isEnabled,
            isVibrationEnabled: isVibrationEnabled,
            label: label,
            targetPage: targetPage,
            startPage: resolvedStartPage,
            pageCount: pageCount,
            volumeLevel: volumeLevel,
            soundUri: soundUri,
            explicitTriggerMillis: explicitTriggerMillis,
            snoozeTriggerMillis: snoozeTriggerMillis,
            isSequential: isSequential,
            soundTitle: soundTitle,
            wirdSurahNumber: wirdSurahNumber,
            startAyah: startAyah,
            dailyAyahCount: dailyAyahCount,
            dailyTimes: dailyTimes
        )
    }

    /// Convenience constructor from an epoch millisecond timestamp.
    public init(
        id: Int,
        timeInMillis: Int64,
        label: String = "ورد القرآن الكريم",
        isEnabled: Bool = true,
        targetPage: Int = 1
    ) {
        let cal = Self.gregorianCalendar()
        let date = Date(timeIntervalSince1970: Double(timeInMillis) / 1000.0)
        let comps = cal.dateComponents([.hour, .minute], from: date)
        self.init(
            id: id,
            hour: comps.hour ?? 5,
            minute: comps.minute ?? 0,
            repeatDays: [],
            isEnabled: isEnabled,
            isVibrationEnabled: true,
            label: label,
            targetPage: targetPage,
            startPage: targetPage,
            pageCount: 5,
            volumeLevel: 100,
            soundUri: nil,
            explicitTriggerMillis: timeInMillis
        )
    }

    public static func currentMillis() -> Int64 {
        Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
    }

    public static func gregorianCalendar(timeZone: TimeZone = .current) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal
    }

    public var isAyahMode: Bool {
        wirdSurahNumber != nil && dailyAyahCount != nil
    }

    public var endAyah: Int? {
        QuranStructure.computeEndAyah(
            surahNumber: wirdSurahNumber,
            startAyah: startAyah,
            dailyAyahCount: dailyAyahCount
        )
    }

    public var endPage: Int {
        QuranStructure.computeEndPage(startPage: startPage, pageCount: pageCount)
    }

    public var effectiveDailyTimes: [DailyAlarmTime] {
        if dailyTimes.isEmpty {
            return [DailyAlarmTime(hour: hour, minute: minute, isEnabled: true)]
        }
        return Self.normalizeDailyTimes(dailyTimes)
    }

    public var enabledDailyTimes: [DailyAlarmTime] {
        let all = effectiveDailyTimes
        let active = all.filter(\.isEnabled)
        if active.isEmpty, let first = all.first {
            return [DailyAlarmTime(hour: first.hour, minute: first.minute, isEnabled: true, label: first.label)]
        }
        return active
    }

    public var isMultiTimeGroup: Bool {
        effectiveDailyTimes.count > 1
    }

    public var activeDailySessionsCount: Int {
        max(enabledDailyTimes.count, 1)
    }

    public func getNextScheduledSlot(fromMillis: Int64 = AlarmItem.currentMillis()) -> DailyAlarmTime {
        let slots = enabledDailyTimes
        if slots.count == 1 { return slots[0] }
        let trigger = copyWith(explicitTriggerMillis: .some(nil), snoozeTriggerMillis: .some(nil))
            .getNextTriggerMillis(fromMillis: fromMillis)
        let cal = Self.gregorianCalendar()
        let comps = cal.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: Double(trigger) / 1000.0))
        let h = comps.hour ?? slots[0].hour
        let m = comps.minute ?? slots[0].minute
        return slots.first(where: { $0.hour == h && $0.minute == m }) ?? slots[0]
    }

    public func displayLabel(for slot: DailyAlarmTime?) -> String {
        let base = label.isEmpty ? "منبه القرآن الكريم" : label
        guard let rawSlotLabel = slot?.label?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawSlotLabel.isEmpty else {
            return base
        }
        if base.contains(rawSlotLabel) {
            return base
        }
        return String("\(base) • \(rawSlotLabel)".prefix(Self.maxLabelLength))
    }

    public func displayLabelMatchingTime(_ timeMillis: Int64) -> String {
        let slots = enabledDailyTimes
        if slots.count <= 1 {
            return displayLabel(for: slots.first)
        }
        let cal = Self.gregorianCalendar()
        let comps = cal.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: Double(timeMillis) / 1000.0))
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let matched = slots.min(by: { a, b in
            let da = abs(a.minutesOfDay - nowMinutes)
            let db = abs(b.minutesOfDay - nowMinutes)
            return min(da, 1440 - da) < min(db, 1440 - db)
        }).flatMap { slot -> DailyAlarmTime? in
            let diff = abs(slot.minutesOfDay - nowMinutes)
            return min(diff, 1440 - diff) <= 2 ? slot : nil
        }
        return displayLabel(for: matched)
    }

    public func getNextSameDayOneShotTriggerMillis(afterMillis: Int64) -> Int64? {
        guard repeatDays.isEmpty else { return nil }
        let slots = enabledDailyTimes
        guard slots.count > 1 else { return nil }
        let cal = Self.gregorianCalendar()
        let refDate = Date(timeIntervalSince1970: Double(afterMillis) / 1000.0)
        for slot in slots {
            let candidate = applySlotTime(to: refDate, hour: slot.hour, minute: slot.minute, calendar: cal)
            let candidateMillis = Int64((candidate.timeIntervalSince1970 * 1000.0).rounded())
            if candidateMillis > afterMillis {
                return candidateMillis
            }
        }
        return nil
    }

    /// Returns a bounds-clamped copy suitable for safe persistence and scheduling.
    public func sanitized() -> AlarmItem {
        let safeSurah = wirdSurahNumber.map { min(max($0, 1), QuranStructure.totalSurahs) }
        let maxAyahs = safeSurah.map { QuranStructure.getSurahByNumber($0).ayahCount }
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeLabel = String((trimmedLabel.isEmpty ? "ورد القرآن الكريم" : trimmedLabel).prefix(Self.maxLabelLength))
        let safeTargetPage = min(max(targetPage, 1), QuranStructure.totalPages)
        let safeStartPage = min(max(startPage, 1), QuranStructure.totalPages)
        let normalizedSlots = Self.normalizeDailyTimes(dailyTimes)
        let primarySlot = normalizedSlots.first(where: \.isEnabled) ?? normalizedSlots.first
        return AlarmItem(
            id: max(id, 0),
            hour: min(max(primarySlot?.hour ?? hour, 0), 23),
            minute: min(max(primarySlot?.minute ?? minute, 0), 59),
            repeatDays: Set(repeatDays.filter { (1...7).contains($0) }),
            isEnabled: isEnabled,
            isVibrationEnabled: isVibrationEnabled,
            label: safeLabel,
            targetPage: safeTargetPage,
            startPage: safeStartPage,
            pageCount: min(max(pageCount, 1), QuranStructure.totalPages),
            volumeLevel: min(max(volumeLevel, 1), 100),
            soundUri: soundUri,
            explicitTriggerMillis: explicitTriggerMillis,
            snoozeTriggerMillis: snoozeTriggerMillis,
            isSequential: isSequential,
            soundTitle: soundTitle,
            wirdSurahNumber: safeSurah,
            startAyah: maxAyahs.flatMap { maxA in startAyah.map { min(max($0, 1), maxA) } },
            dailyAyahCount: maxAyahs.flatMap { maxA in dailyAyahCount.map { min(max($0, 1), maxA) } },
            dailyTimes: normalizedSlots
        )
    }

    public func copyWith(
        id: Int? = nil,
        hour: Int? = nil,
        minute: Int? = nil,
        repeatDays: Set<Int>? = nil,
        isEnabled: Bool? = nil,
        isVibrationEnabled: Bool? = nil,
        label: String? = nil,
        targetPage: Int? = nil,
        startPage: Int? = nil,
        pageCount: Int? = nil,
        volumeLevel: Int? = nil,
        soundUri: String?? = nil,
        explicitTriggerMillis: Int64?? = nil,
        snoozeTriggerMillis: Int64?? = nil,
        isSequential: Bool? = nil,
        soundTitle: String?? = nil,
        wirdSurahNumber: Int?? = nil,
        startAyah: Int?? = nil,
        dailyAyahCount: Int?? = nil,
        dailyTimes: [DailyAlarmTime]? = nil
    ) -> AlarmItem {
        AlarmItem(
            id: id ?? self.id,
            hour: hour ?? self.hour,
            minute: minute ?? self.minute,
            repeatDays: repeatDays ?? self.repeatDays,
            isEnabled: isEnabled ?? self.isEnabled,
            isVibrationEnabled: isVibrationEnabled ?? self.isVibrationEnabled,
            label: label ?? self.label,
            targetPage: targetPage ?? self.targetPage,
            startPage: startPage ?? self.startPage,
            pageCount: pageCount ?? self.pageCount,
            volumeLevel: volumeLevel ?? self.volumeLevel,
            soundUri: soundUri ?? self.soundUri,
            explicitTriggerMillis: explicitTriggerMillis ?? self.explicitTriggerMillis,
            snoozeTriggerMillis: snoozeTriggerMillis ?? self.snoozeTriggerMillis,
            isSequential: isSequential ?? self.isSequential,
            soundTitle: soundTitle ?? self.soundTitle,
            wirdSurahNumber: wirdSurahNumber ?? self.wirdSurahNumber,
            startAyah: startAyah ?? self.startAyah,
            dailyAyahCount: dailyAyahCount ?? self.dailyAyahCount,
            dailyTimes: dailyTimes ?? self.dailyTimes
        )
    }

    public func advanceToNextWird() -> AlarmItem {
        guard isSequential else {
            return copyWith(
                explicitTriggerMillis: .some(nil),
                snoozeTriggerMillis: .some(nil)
            )
        }

        if isAyahMode, let surahNum = wirdSurahNumber {
            let surah = QuranStructure.getSurahByNumber(surahNum)
            let currentStart = min(max(startAyah ?? 1, 1), surah.ayahCount)
            let currentEnd = endAyah ?? currentStart
            let nextStartAyah = currentEnd >= surah.ayahCount ? 1 : (currentEnd + 1)
            return copyWith(
                explicitTriggerMillis: .some(nil),
                snoozeTriggerMillis: .some(nil),
                startAyah: .some(nextStartAyah)
            )
        }

        let safeStart = min(max(startPage, 1), 604)
        let safeCount = max(pageCount, 1)
        let nextStart = QuranStructure.positiveMod(safeStart + safeCount - 1, 604) + 1
        return copyWith(
            targetPage: nextStart,
            startPage: nextStart,
            explicitTriggerMillis: .some(nil),
            snoozeTriggerMillis: .some(nil)
        )
    }

    public func isOneShotExpired(nowMillis: Int64 = AlarmItem.currentMillis()) -> Bool {
        guard repeatDays.isEmpty else { return false }
        guard let explicit = explicitTriggerMillis else { return false }
        if explicit > nowMillis { return false }
        return getNextSameDayOneShotTriggerMillis(afterMillis: nowMillis) == nil
    }

    public func getEffectiveNextTriggerMillis(fromMillis: Int64 = AlarmItem.currentMillis()) -> Int64 {
        let primary = getNextTriggerMillis(fromMillis: fromMillis)
        if let snooze = snoozeTriggerMillis, snooze > fromMillis {
            return min(primary, snooze)
        }
        return primary
    }

    public var timeInMillis: Int64 {
        getNextTriggerMillis()
    }

    public func getNextTriggerMillis(fromMillis: Int64 = AlarmItem.currentMillis()) -> Int64 {
        if let explicit = explicitTriggerMillis, explicit > fromMillis {
            return explicit
        }

        let slots = enabledDailyTimes
        let cal = Self.gregorianCalendar()
        let nowDate = Date(timeIntervalSince1970: Double(fromMillis) / 1000.0)

        if repeatDays.isEmpty {
            for dayOffset in 0...1 {
                guard let shiftedDay = cal.date(byAdding: .day, value: dayOffset, to: nowDate) else { continue }
                for slot in slots {
                    let candidate = applySlotTime(to: shiftedDay, hour: slot.hour, minute: slot.minute, calendar: cal)
                    let candidateMillis = Int64((candidate.timeIntervalSince1970 * 1000.0).rounded())
                    if candidateMillis > fromMillis {
                        return candidateMillis
                    }
                }
            }
            let firstSlot = slots[0]
            let tomorrow = cal.date(byAdding: .day, value: 1, to: nowDate) ?? nowDate.addingTimeInterval(86_400)
            let adjusted = applySlotTime(to: tomorrow, hour: firstSlot.hour, minute: firstSlot.minute, calendar: cal)
            return Int64((adjusted.timeIntervalSince1970 * 1000.0).rounded())
        }

        for dayOffset in 0...7 {
            if let shiftedDay = cal.date(byAdding: .day, value: dayOffset, to: nowDate) {
                let weekday = cal.component(.weekday, from: shiftedDay)
                if repeatDays.contains(weekday) {
                    for slot in slots {
                        let candidate = applySlotTime(to: shiftedDay, hour: slot.hour, minute: slot.minute, calendar: cal)
                        let candidateMillis = Int64((candidate.timeIntervalSince1970 * 1000.0).rounded())
                        if candidateMillis > fromMillis {
                            return candidateMillis
                        }
                    }
                }
            }
        }

        let firstSlot = slots[0]
        let fallback = cal.date(byAdding: .day, value: 7, to: nowDate) ?? nowDate.addingTimeInterval(7 * 86_400)
        let adjustedFallback = applySlotTime(to: fallback, hour: firstSlot.hour, minute: firstSlot.minute, calendar: cal)
        return Int64((adjustedFallback.timeIntervalSince1970 * 1000.0).rounded())
    }

    private func applySlotTime(to date: Date, hour slotHour: Int, minute slotMinute: Int, calendar: Calendar) -> Date {
        var comps = calendar.dateComponents([.year, .month, .day], from: date)
        comps.hour = slotHour
        comps.minute = slotMinute
        comps.second = 0
        comps.nanosecond = 0
        return calendar.date(from: comps) ?? date
    }
}
