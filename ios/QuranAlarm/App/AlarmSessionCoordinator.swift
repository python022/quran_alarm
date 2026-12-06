import Combine
import Foundation
import UIKit
import UserNotifications

public struct PreviewAlarmConfiguration: Equatable {
    public let startPage: Int
    public let pageCount: Int
    public let volumeLevel: Int
    public let isVibrate: Bool
    public let soundUri: String?
    public let wirdSurahNumber: Int?
    public let startAyah: Int?
    public let dailyAyahCount: Int?
    public let label: String

    public init(
        startPage: Int = 1,
        pageCount: Int = 1,
        volumeLevel: Int = 100,
        isVibrate: Bool = true,
        soundUri: String? = nil,
        wirdSurahNumber: Int? = nil,
        startAyah: Int? = nil,
        dailyAyahCount: Int? = nil,
        label: String = "معاينة منبه الورد القرآني"
    ) {
        self.startPage = min(max(startPage, 1), QuranStructure.totalPages)
        self.pageCount = min(max(pageCount, 1), QuranStructure.totalPages)
        self.volumeLevel = min(max(volumeLevel, 1), 100)
        self.isVibrate = isVibrate
        self.soundUri = soundUri
        self.wirdSurahNumber = wirdSurahNumber
        self.startAyah = startAyah
        self.dailyAyahCount = dailyAyahCount
        self.label = label
    }
}

/// Coordinates foreground/notification alarm delivery, active session restoration,
/// time/timezone rescheduling, screen wake lock, and audio silencing across the app lifecycle.
@MainActor
public final class AlarmSessionCoordinator: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    public static let previewAlarmId = -999
    /// Grace window before a one-shot alarm is marked expired so opening the app at T+1ms
    /// never disables the alarm before foreground check or notification delivery fires.
    public static let oneShotExpiryGraceMillis: Int64 = 15_000

    @Published public var activeAlertViewModel: AlarmAlertViewModel?
    @Published public var isPresentingAlert: Bool = false

    private let repository: AlarmRepository
    private let scheduler: AlarmScheduler
    private let sessionStore: AlarmSessionStore
    private let pageManager: QuranPageManager?
    private let lineBoundsRepository: LineBoundsRepository
    private let audioManager: SmartAlarmAudioManager
    private let isUITestMode: Bool
    private weak var alarmViewModel: AlarmViewModel?
    private var foregroundCheckTimer: Timer?
    private var notificationObservers: [NSObjectProtocol] = []
    private var triggeredAlarmKeys: Set<String> = []

    private static func defaultUITestMode() -> Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-UITestMode")
        #else
        return false
        #endif
    }

    public init(
        repository: AlarmRepository,
        scheduler: AlarmScheduler,
        sessionStore: AlarmSessionStore,
        pageManager: QuranPageManager? = QuranPageManager(),
        lineBoundsRepository: LineBoundsRepository = AyahInfoLineBoundsRepositoryImpl(),
        audioManager: SmartAlarmAudioManager = SmartAlarmAudioManager(),
        isUITestMode: Bool? = nil,
        registerSystemHooks: Bool = true
    ) {
        self.repository = repository
        self.scheduler = scheduler
        self.sessionStore = sessionStore
        self.pageManager = pageManager
        self.lineBoundsRepository = lineBoundsRepository
        self.audioManager = audioManager
        self.isUITestMode = isUITestMode ?? Self.defaultUITestMode()
        super.init()

        if !self.isUITestMode && registerSystemHooks {
            UNUserNotificationCenter.current().delegate = self
            startForegroundTriggerMonitor()
            registerTimeAndZoneObservers()
        }
    }

    deinit {
        foregroundCheckTimer?.invalidate()
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func attachAlarmViewModel(_ viewModel: AlarmViewModel) {
        self.alarmViewModel = viewModel
        viewModel.onAlarmScheduled = { [weak self] alarm in
            self?.markAlarmSavedInCurrentMinute(alarm)
        }
    }

    public func restoreActiveSessionIfNeeded() {
        guard !isPresentingAlert, let session = sessionStore.loadSession(), session.active else {
            return
        }
        let vm = buildAlertViewModel()
        let stageOverride: AlarmAlertStage = session.stage == AlarmSessionStore.stageRinging ? .ringing : .mushafReading
        if stageOverride == .ringing && !isUITestMode {
            audioManager.startAlarm(
                soundUriString: session.soundUri,
                volumeLevel: session.volumeLevel,
                isVibrationEnabled: session.isVibrate
            )
        } else if stageOverride == .mushafReading && session.alarmId >= 0 {
            scheduler.cancelFollowUps(alarmId: session.alarmId)
        }
        vm.initialize(
            alarmId: session.alarmId,
            alarmLabel: session.label,
            rawStartPage: session.startPage,
            rawPageCount: session.pageCount,
            isSnoozeEnabled: true,
            isFreshTrigger: false,
            wirdSurahNumber: session.wirdSurahNumber,
            startAyah: session.startAyah,
            dailyAyahCount: session.dailyAyahCount,
            initialStageOverride: stageOverride
        )
        present(viewModel: vm)
    }

    public func presentPreview(config: PreviewAlarmConfiguration) {
        let vm = buildAlertViewModel()
        if !isUITestMode {
            audioManager.startAlarm(
                soundUriString: config.soundUri,
                volumeLevel: config.volumeLevel,
                isVibrationEnabled: config.isVibrate
            )
        }
        vm.initialize(
            alarmId: Self.previewAlarmId,
            alarmLabel: config.label,
            rawStartPage: config.startPage,
            rawPageCount: config.pageCount,
            isSnoozeEnabled: true,
            isFreshTrigger: true,
            wirdSurahNumber: config.wirdSurahNumber,
            startAyah: config.startAyah,
            dailyAyahCount: config.dailyAyahCount
        )
        present(viewModel: vm)
    }

    public func presentPreview(
        volumeLevel: Int,
        isVibrate: Bool,
        soundUri: String?
    ) {
        presentPreview(
            config: PreviewAlarmConfiguration(
                volumeLevel: volumeLevel,
                isVibrate: isVibrate,
                soundUri: soundUri
            )
        )
    }

    public func presentAlarmSession(
        alarm: AlarmItem,
        initialStage: AlarmAlertStage = .ringing,
        playAudio: Bool = true
    ) {
        sessionStore.saveSession(
            PersistedAlarmSession(
                active: true,
                stage: initialStage.rawValue,
                alarmId: alarm.id,
                label: alarm.label,
                startPage: alarm.startPage,
                pageCount: alarm.pageCount,
                volumeLevel: alarm.volumeLevel,
                isVibrate: alarm.isVibrationEnabled,
                soundUri: alarm.soundUri,
                wirdSurahNumber: alarm.wirdSurahNumber,
                startAyah: alarm.startAyah,
                dailyAyahCount: alarm.dailyAyahCount
            )
        )

        if initialStage == .mushafReading && alarm.id >= 0 {
            scheduler.cancelFollowUps(alarmId: alarm.id)
        } else if playAudio && initialStage == .ringing && !isUITestMode {
            audioManager.startAlarm(
                soundUriString: alarm.soundUri,
                volumeLevel: alarm.volumeLevel,
                isVibrationEnabled: alarm.isVibrationEnabled
            )
        }

        let vm = buildAlertViewModel()
        vm.initialize(
            alarmId: alarm.id,
            alarmLabel: alarm.label,
            rawStartPage: alarm.startPage,
            rawPageCount: alarm.pageCount,
            isSnoozeEnabled: true,
            isFreshTrigger: true,
            wirdSurahNumber: alarm.wirdSurahNumber,
            startAyah: alarm.startAyah,
            dailyAyahCount: alarm.dailyAyahCount,
            initialStageOverride: initialStage
        )
        present(viewModel: vm)
    }

    public func finishSession() {
        activeAlertViewModel?.cancelPendingTasks()
        audioManager.stopAlarm()
        sessionStore.clearSession()
        UIApplication.shared.isIdleTimerDisabled = false
        isPresentingAlert = false
        activeAlertViewModel = nil
        alarmViewModel?.loadAlarms()
    }

    public func handleAppDidEnterBackground() {
        if isPresentingAlert, let active = activeAlertViewModel?.uiState, active.alarmId < 0 {
            finishSession()
        }
    }

    public func handleAppDidBecomeActive() {
        checkForegroundDueAlarms()
        rescheduleAllActiveAlarmsOnTimeChange()
    }

    public func markAlarmSavedInCurrentMinute(_ alarm: AlarmItem, nowDate: Date = Date()) {
        let cal = AlarmItem.gregorianCalendar()
        let comps = cal.dateComponents([.hour, .minute], from: nowDate)
        let matchesAnySlot = alarm.enabledDailyTimes.contains {
            $0.hour == comps.hour && $0.minute == comps.minute
        }
        if matchesAnySlot {
            let minuteBucket = Int64(nowDate.timeIntervalSince1970) / 60
            insertTriggeredAlarmKey("alarm_\(alarm.id)_\(minuteBucket)")
        }
    }

    public func rescheduleAllActiveAlarmsOnTimeChange(
        nowMillis: Int64 = AlarmItem.currentMillis(),
        forceRecalculateRepeating: Bool = false
    ) {
        guard !isUITestMode else { return }
        let activeAlarms = repository.getActiveAlarms()
        var alarmsToPersist: [AlarmItem] = []
        var alarmsToSchedule: [AlarmItem] = []
        let expiryCutoffMillis = nowMillis - Self.oneShotExpiryGraceMillis

        for alarm in activeAlarms {
            let pendingSnooze = alarm.snoozeTriggerMillis.flatMap { $0 > nowMillis ? $0 : nil }
            let hadExpiredSnooze = alarm.snoozeTriggerMillis != nil && pendingSnooze == nil
            let normalized = hadExpiredSnooze ? alarm.copyWith(snoozeTriggerMillis: .some(nil)) : alarm

            if normalized.repeatDays.isEmpty {
                let nextSameDay = normalized.getNextSameDayOneShotTriggerMillis(afterMillis: nowMillis)
                let isExpired = (normalized.isOneShotExpired(nowMillis: expiryCutoffMillis)
                    || (hadExpiredSnooze && normalized.explicitTriggerMillis == nil && nextSameDay == nil))
                    && pendingSnooze == nil
                if isExpired {
                    alarmsToPersist.append(normalized.copyWith(isEnabled: false, snoozeTriggerMillis: .some(nil)))
                } else if let nextSameDay,
                          (normalized.explicitTriggerMillis == nil || (normalized.explicitTriggerMillis ?? 0) <= expiryCutoffMillis),
                          pendingSnooze == nil {
                    let withNextSameDay = normalized.copyWith(explicitTriggerMillis: .some(nextSameDay))
                    alarmsToPersist.append(withNextSameDay)
                    alarmsToSchedule.append(withNextSameDay)
                } else if (forceRecalculateRepeating || normalized.explicitTriggerMillis == nil) && pendingSnooze == nil {
                    let recalculated = normalized
                        .copyWith(explicitTriggerMillis: .some(nil))
                        .getNextTriggerMillis(fromMillis: nowMillis)
                    let withExplicit = normalized.copyWith(explicitTriggerMillis: .some(recalculated))
                    alarmsToPersist.append(withExplicit)
                    alarmsToSchedule.append(withExplicit)
                } else {
                    if normalized != alarm {
                        alarmsToPersist.append(normalized)
                    }
                    alarmsToSchedule.append(normalized)
                }
            } else {
                let needsRecalc = forceRecalculateRepeating
                    || normalized.explicitTriggerMillis == nil
                    || (normalized.explicitTriggerMillis ?? 0) <= nowMillis
                let refreshed: AlarmItem
                if needsRecalc {
                    let nextTime = normalized.copyWith(explicitTriggerMillis: .some(nil)).getNextTriggerMillis(fromMillis: nowMillis)
                    refreshed = normalized.copyWith(explicitTriggerMillis: .some(nextTime))
                } else {
                    refreshed = normalized
                }
                if refreshed != alarm {
                    alarmsToPersist.append(refreshed)
                }
                alarmsToSchedule.append(refreshed)
            }
        }

        if !alarmsToPersist.isEmpty {
            repository.saveAlarms(alarmsToPersist)
        }
        scheduler.rescheduleAll(alarmsToSchedule)
        alarmViewModel?.loadAlarms()
    }

    private func present(viewModel: AlarmAlertViewModel) {
        UIApplication.shared.isIdleTimerDisabled = true
        activeAlertViewModel = viewModel
        isPresentingAlert = true
    }

    private func buildAlertViewModel() -> AlarmAlertViewModel {
        AlarmAlertViewModel(
            lineBoundsRepository: lineBoundsRepository,
            pageManager: pageManager,
            alarmRepository: repository,
            alarmScheduler: scheduler,
            progressStore: sessionStore,
            onSilenceAudio: { [weak self] in
                self?.audioManager.stopAlarm()
                if let active = self?.activeAlertViewModel?.uiState, active.alarmId >= 0 {
                    self?.sessionStore.markReadingStage(
                        alarmId: active.alarmId,
                        label: active.alarmLabel,
                        startPage: active.startPage,
                        pageCount: active.pageCount,
                        wirdSurahNumber: active.wirdSurahNumber,
                        startAyah: active.startAyah,
                        dailyAyahCount: active.dailyAyahCount
                    )
                }
            }
        )
    }

    private func registerTimeAndZoneObservers() {
        let sigObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.significantTimeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rescheduleAllActiveAlarmsOnTimeChange(forceRecalculateRepeating: true)
            }
        }
        let tzObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemTimeZoneDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rescheduleAllActiveAlarmsOnTimeChange(forceRecalculateRepeating: true)
            }
        }
        notificationObservers.append(contentsOf: [sigObserver, tzObserver])
    }

    private func startForegroundTriggerMonitor() {
        foregroundCheckTimer?.invalidate()
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkForegroundDueAlarms()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        foregroundCheckTimer = timer
    }

    internal func checkForegroundDueAlarms(nowDate: Date = Date()) {
        guard !isPresentingAlert else { return }
        let nowMillis = Int64((nowDate.timeIntervalSince1970 * 1000.0).rounded())
        let cal = AlarmItem.gregorianCalendar()
        let nowComps = cal.dateComponents([.year, .month, .day, .hour, .minute, .weekday, .second], from: nowDate)
        guard let curHour = nowComps.hour,
              let curMinute = nowComps.minute,
              let curWeekday = nowComps.weekday else {
            return
        }
        let curSecond = nowComps.second ?? 0

        for alarm in repository.getActiveAlarms() {
            if let snooze = alarm.snoozeTriggerMillis, nowMillis >= snooze, (nowMillis - snooze) <= 5_000 {
                let key = "snooze_\(alarm.id)_\(snooze / 60_000)"
                if !triggeredAlarmKeys.contains(key) {
                    insertTriggeredAlarmKey(key)
                    presentAlarmSession(alarm: alarm, initialStage: .ringing, playAudio: true)
                    return
                }
            }

            guard curSecond <= 5 else { continue }

            if alarm.repeatDays.isEmpty {
                let matchedSlot = alarm.enabledDailyTimes.first { $0.hour == curHour && $0.minute == curMinute }
                if let explicit = alarm.explicitTriggerMillis {
                    guard nowMillis >= explicit, (nowMillis - explicit) <= 5_000 else { continue }
                } else {
                    guard matchedSlot != nil else { continue }
                }
                let minuteBucket = Int64(nowDate.timeIntervalSince1970) / 60
                let key = "alarm_\(alarm.id)_\(minuteBucket)"
                if !triggeredAlarmKeys.contains(key) {
                    insertTriggeredAlarmKey(key)
                    let sessionAlarm = alarm.copyWith(label: alarm.displayLabelMatchingTime(nowMillis))
                    presentAlarmSession(alarm: sessionAlarm, initialStage: .ringing, playAudio: true)
                    return
                }
            } else if alarm.repeatDays.contains(curWeekday),
                      let matchedSlot = alarm.enabledDailyTimes.first(where: { $0.hour == curHour && $0.minute == curMinute }) {
                let minuteBucket = Int64(nowDate.timeIntervalSince1970) / 60
                let key = "alarm_\(alarm.id)_\(minuteBucket)"
                if !triggeredAlarmKeys.contains(key) {
                    insertTriggeredAlarmKey(key)
                    let sessionAlarm = alarm.copyWith(label: alarm.displayLabel(for: matchedSlot))
                    presentAlarmSession(alarm: sessionAlarm, initialStage: .ringing, playAudio: true)
                    return
                }
            }
        }
    }

    private func insertTriggeredAlarmKey(_ key: String) {
        if triggeredAlarmKeys.count >= 128 {
            triggeredAlarmKeys.removeAll(keepingCapacity: true)
        }
        triggeredAlarmKeys.insert(key)
    }

    // MARK: - UNUserNotificationCenterDelegate

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let userInfo = notification.request.content.userInfo
        Task { @MainActor [weak self] in
            guard let self else {
                completionHandler([])
                return
            }
            self.handleWillPresentNotification(userInfo: userInfo, completionHandler: completionHandler)
        }
    }

    internal func handleWillPresentNotification(
        userInfo: [AnyHashable: Any],
        completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let alarmId = userInfo["alarmId"] as? Int
        if let alarmId, alarmId >= 0, repository.getAlarmById(alarmId)?.isEnabled == false {
            scheduler.cancel(alarmId: alarmId)
            completionHandler([])
            return
        }

        if !isPresentingAlert, let alarm = resolveAlarm(from: userInfo) {
            presentAlarmSession(alarm: alarm, initialStage: .ringing, playAudio: true)
            completionHandler([.banner])
        } else if isPresentingAlert {
            if let activeState = activeAlertViewModel?.uiState,
               let alarmId,
               activeState.alarmId == alarmId {
                if activeState.stage == .mushafReading && alarmId >= 0 {
                    scheduler.cancelFollowUps(alarmId: alarmId)
                }
                completionHandler([])
            } else {
                completionHandler([.banner])
            }
        } else {
            completionHandler([.banner])
        }
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let actionId = response.actionIdentifier
        let userInfo = response.notification.request.content.userInfo

        Task { @MainActor [weak self] in
            defer { completionHandler() }
            self?.handleNotificationResponse(actionIdentifier: actionId, userInfo: userInfo)
        }
    }

    internal func handleNotificationResponse(actionIdentifier: String, userInfo: [AnyHashable: Any]) {
        guard let alarm = resolveAlarm(from: userInfo) else { return }

        if actionIdentifier == IOSAlarmSchedulerImpl.actionSnoozeIdentifier {
            if isPresentingAlert, activeAlertViewModel?.uiState.alarmId == alarm.id {
                finishSession()
            } else {
                audioManager.stopAlarm()
                sessionStore.clearSession()
            }
            let snoozeTime = AlarmItem.currentMillis() + 5 * 60_000
            let snoozeItem = alarm.copyWith(isEnabled: true, snoozeTriggerMillis: .some(snoozeTime))
            repository.saveAlarm(snoozeItem)
            scheduler.scheduleSnooze(snoozeItem, triggerMillis: snoozeTime)
            alarmViewModel?.loadAlarms()
        } else if actionIdentifier == IOSAlarmSchedulerImpl.actionStartWirdIdentifier {
            presentAlarmSession(alarm: alarm, initialStage: .mushafReading, playAudio: false)
        } else {
            presentAlarmSession(alarm: alarm, initialStage: .ringing, playAudio: true)
        }
    }

    private func resolveAlarm(from userInfo: [AnyHashable: Any]) -> AlarmItem? {
        guard let alarmId = userInfo["alarmId"] as? Int else { return nil }
        if let stored = repository.getAlarmById(alarmId) {
            if let notifLabel = userInfo["alarmLabel"] as? String, !notifLabel.isEmpty {
                return stored.copyWith(label: notifLabel)
            }
            return stored
        }
        let label = userInfo["alarmLabel"] as? String ?? "ورد القرآن الكريم"
        let startPage = userInfo["startPage"] as? Int ?? 1
        let pageCount = userInfo["pageCount"] as? Int ?? 1
        let volume = userInfo["volumeLevel"] as? Int ?? 100
        let isVibrate = userInfo["isVibrate"] as? Bool ?? true
        let soundUri = userInfo["soundUri"] as? String
        let surahNum = userInfo["wirdSurahNumber"] as? Int
        let startAyah = userInfo["startAyah"] as? Int
        let dailyAyahs = userInfo["dailyAyahCount"] as? Int

        return AlarmItem(
            id: max(alarmId, 0),
            hour: 5,
            minute: 0,
            isVibrationEnabled: isVibrate,
            label: label,
            targetPage: startPage,
            startPage: startPage,
            pageCount: pageCount,
            volumeLevel: volume,
            soundUri: soundUri,
            wirdSurahNumber: surahNum,
            startAyah: startAyah,
            dailyAyahCount: dailyAyahs
        )
    }
}
