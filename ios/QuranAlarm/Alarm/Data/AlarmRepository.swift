import Foundation

public protocol AlarmRepository {
    func saveAlarm(_ alarm: AlarmItem)
    func saveAlarms(_ alarms: [AlarmItem])
    func getAllAlarms() -> [AlarmItem]
    func getActiveAlarms() -> [AlarmItem]
    func getAlarmById(_ id: Int) -> AlarmItem?
    func deleteAlarm(_ id: Int)
    func cleanupOrphanedCustomSounds()
}

/// Offline UserDefaults JSON implementation of AlarmRepository.
public final class AlarmRepositoryImpl: AlarmRepository {
    private static let storageKey = "quran_alarms_v1"
    private let userDefaults: UserDefaults
    private let storageKey: String
    private let lock = NSRecursiveLock()

    public init(userDefaults: UserDefaults = .standard, storageKey: String = "quran_alarms_v1") {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    public func saveAlarm(_ alarm: AlarmItem) {
        saveAlarms([alarm])
    }

    public func saveAlarms(_ alarms: [AlarmItem]) {
        guard !alarms.isEmpty else { return }

        var previousSoundURIs: [String] = []
        lock.lock()
        var byId: [Int: AlarmItem] = [:]
        for existing in readAllUnlocked() {
            byId[existing.id] = existing
        }

        for alarm in alarms {
            if let oldUri = byId[alarm.id]?.soundUri, oldUri != alarm.soundUri {
                previousSoundURIs.append(oldUri)
            }
            byId[alarm.id] = alarm.sanitized()
        }
        writeAllUnlocked(Array(byId.values))
        lock.unlock()

        for oldUri in previousSoundURIs {
            deleteUnusedCustomSound(oldUri)
        }
    }

    public func getAllAlarms() -> [AlarmItem] {
        lock.lock()
        defer { lock.unlock() }
        return readAllUnlocked()
            .sorted { lhs, rhs in
                if lhs.hour != rhs.hour { return lhs.hour < rhs.hour }
                if lhs.minute != rhs.minute { return lhs.minute < rhs.minute }
                return lhs.id < rhs.id
            }
    }

    public func getActiveAlarms() -> [AlarmItem] {
        getAllAlarms().filter(\.isEnabled)
    }

    public func getAlarmById(_ id: Int) -> AlarmItem? {
        lock.lock()
        defer { lock.unlock() }
        return readAllUnlocked().first(where: { $0.id == id })
    }

    public func deleteAlarm(_ id: Int) {
        lock.lock()
        let existing = readAllUnlocked()
        let removedSoundUri = existing.first(where: { $0.id == id })?.soundUri
        let filtered = existing.filter { $0.id != id }
        writeAllUnlocked(filtered)
        lock.unlock()

        if let removedSoundUri {
            deleteUnusedCustomSound(removedSoundUri)
        }
    }

    public func cleanupOrphanedCustomSounds() {
        let referenced = Set(getAllAlarms().compactMap(\.soundUri))
        CustomSoundStorage.cleanupOrphanedSounds(referencedUriStrings: referenced)
    }

    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        userDefaults.removeObject(forKey: storageKey)
    }

    private struct LossyAlarmItem: Decodable {
        let value: AlarmItem?

        init(from decoder: Decoder) {
            self.value = try? AlarmItem(from: decoder)
        }
    }

    private func readAllUnlocked() -> [AlarmItem] {
        guard let data = userDefaults.data(forKey: storageKey) else { return [] }
        guard let decoded = try? JSONDecoder().decode([LossyAlarmItem].self, from: data) else {
            return []
        }
        var seen = Set<Int>()
        return decoded.compactMap { wrapper in
            guard let item = wrapper.value, seen.insert(item.id).inserted else { return nil }
            return item.sanitized()
        }
    }

    private func writeAllUnlocked(_ alarms: [AlarmItem]) {
        if let data = try? JSONEncoder().encode(alarms) {
            userDefaults.set(data, forKey: storageKey)
        }
    }

    private func deleteUnusedCustomSound(_ uriString: String) {
        let stillReferenced = getAllAlarms().contains { $0.soundUri == uriString }
        CustomSoundStorage.deleteIfUnused(uriString: uriString, stillReferenced: stillReferenced)
    }
}
