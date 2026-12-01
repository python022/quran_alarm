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
/// time/timezone rescheduling, home-gesture escape reminders, screen wake lock, and audio silencing.
@MainActor
public final class AlarmSessionCoordinator: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    public static let previewAlarmId = -999

    @Published public var activeAlertViewModel: AlarmAlertViewModel?
    @Published public var isPresentingAlert: Bool = false

    private let repository: AlarmRepository
    private let scheduler: AlarmScheduler
    private let sessionStore: AlarmSessionStore
    private let pageManager: QuranPageManager?
    private let lineBoundsRepository: LineBoundsRepository
    private let audioManager: SmartAlarmAudioManager
    private let isUITestMode: Bool
    private let disableAudioOutput: Bool
    private weak var alarmViewModel: AlarmViewModel?
    private var foregroundCheckTimer: Timer?
    private var notificationObservers: [NSObjectProtocol] = []
    private var triggeredAlarmKeys: Set<String> = []

    public init(
        repository: AlarmRepository,
        scheduler: AlarmScheduler,
        sessionStore: AlarmSessionStore,
        pageManager: QuranPageManager? = QuranPageManager(),
        lineBoundsRepository: LineBoundsRepository = AyahInfoLineBoundsRepositoryImpl(),
        audioManager: SmartAlarmAudioManager = SmartAlarmAudioManager(),
        isUITestMode: Bool = UITestLaunchFlags.isUITestMode,
        disableAudioOutput: Bool = UITestLaunchFlags.skipSystemPrompts,
        registerSystemHooks: Bool = true
    ) {
        self.repository = repository
        self.scheduler = scheduler
        self.sessionStore = sessionStore
        self.pageManager = pageManager
        self.lineBoundsRepository = lineBoundsRepository
        self.audioManager = audioManager
        self.isUITestMode = isUITestMode
        self.disableAudioOutput = isUITestMode || disableAudioOutput
        super.init()

        if !isUITestMode && registerSystemHooks {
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
        // Orphaned-session lockout guard: if the backing alarm was deleted, clear the session cleanly.
        if session.alarmId >= 0, repository.getAlarmById(session.alarmId) == nil {
            sessionStore.clearSession()
            scheduler.cancelSessionEscapeReminders(alarmId: session.alarmId)
            return
        }
        scheduler.cancelSessionEscapeReminders(alarmId: session.alarmId)
        let vm = buildAlertViewModel()
        let stageOverride: AlarmAlertStage = session.stage == AlarmSessionStore.stageRinging ? .ringing : .mushafReading
        if stageOverride == .ringing && !disableAudioOutput {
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
        if !disableAudioOutput {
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
        if alarm.id >= 0 {
            scheduler.cancelSessionEscapeReminders(alarmId: alarm.id)
            let minuteBucket = AlarmItem.currentMillis() / 60_000
            insertTriggeredAlarmKey("alarm_\(alarm.id)_\(minuteBucket)")
            if let snooze = alarm.snoozeTriggerMillis {
                insertTriggeredAlarmKey("snooze_\(alarm.id)_\(snooze / 60_000)")
            }
        }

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
        } else if playAudio && initialStage == .ringing && !disableAudioOutput {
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
        let finishedAlarmId = activeAlertViewModel?.uiState.alarmId ?? sessionStore.loadSession()?.alarmId
        if let finishedAlarmId, finishedAlarmId >= 0 {
            scheduler.cancelSessionEscapeReminders(alarmId: finishedAlarmId)
        }
        activeAlertViewModel?.cancelPendingTasks()
        audioManager.stopAlarm()
        sessionStore.clearSession()
        UIApplication.shared.isIdleTimerDisabled = false
        isPresentingAlert = false
        activeAlertViewModel = nil
        alarmViewModel?.loadAlarms()
    }

    public func handleAppDidEnterBackground() {
        guard isPresentingAlert, let active = activeAlertViewModel?.uiState else { return }
        if active.alarmId < 0 {
            finishSession()
            return
        }

        // Real alarm or unfinished Mushaf reading: stop foreground audio cleanly, preserve session in store,
        // and schedule compensatory Time-Sensitive lock-screen reminders so swiping Home cannot silently bypass the Wird.
        audioManager.stopAlarm()
        let storedSession = sessionStore.loadSession()
        let baseAlarm = repository.getAlarmById(active.alarmId) ?? AlarmItem(
            id: active.alarmId,
            hour: 5,
            minute: 0,
            isVibrationEnabled: storedSession?.isVibrate ?? true,
            label: active.alarmLabel,
            targetPage: active.startPage,
            startPage: active.startPage,
            pageCount: active.pageCount,
            volumeLevel: storedSession?.volumeLevel ?? 100,
            soundUri: storedSession?.soundUri,
            wirdSurahNumber: active.wirdSurahNumber,
            startAyah: active.startAyah,
            dailyAyahCount: active.dailyAyahCount
        )
        scheduler.scheduleSessionEscapeReminders(
            baseAlarm,
            isReadingStage: active.stage == .mushafReading
        )
    }

    public func handleAppDidBecomeActive(nowDate: Date = Date()) {
        restoreActiveSessionIfNeeded()

        if isPresentingAlert, let active = activeAlertViewModel?.uiState {
            if active.alarmId >= 0 {
                scheduler.cancelSessionEscapeReminders(alarmId: active.alarmId)
            }
            if active.stage == .ringing, active.alarmId >= 0, !disableAudioOutput, audioManager.playbackState != .blaring {
                let stored = sessionStore.loadSession()
                let repoAlarm = repository.getAlarmById(active.alarmId)
                audioManager.startAlarm(
                    soundUriString: stored?.soundUri ?? repoAlarm?.soundUri,
                    volumeLevel: stored?.volumeLevel ?? repoAlarm?.volumeLevel ?? 100,
                    isVibrationEnabled: stored?.isVibrate ?? repoAlarm?.isVibrationEnabled ?? true
                )
            }
            // Never reschedule/disable alarms while an active ringing or reading session is on screen!
            return
        }

        // Catch any alarm that triggered within the 95s notification window (e.g. user tapped app icon at +8s)
        // BEFORE expiring one-shot or snooze triggers!
        checkForegroundDueAlarms(
            nowDate: nowDate,
            catchUpWindowMillis: IOSAlarmSchedulerImpl.postTriggerWindowMillis
        )
        guard !isPresentingAlert else { return }

        let nowMillis = Int64((nowDate.timeIntervalSince1970 * 1000.0).rounded())
        rescheduleAllActiveAlarmsOnTimeChange(nowMillis: nowMillis)
    }

    public func markAlarmSavedInCurrentMinute(_ alarm: AlarmItem, nowDate: Date = Date()) {
        let cal = AlarmItem.gregorianCalendar()
        let comps = cal.dateComponents([.hour, .minute], from: nowDate)
        if comps.hour == alarm.hour && comps.minute == alarm.minute {
            let minuteBucket = Int64(nowDate.timeIntervalSince1970) / 60
            insertTriggeredAlarmKey("alarm_\(alarm.id)_\(minuteBucket)")
        }
    }

    public func rescheduleAllActiveAlarmsOnTimeChange(nowMillis: Int64 = AlarmItem.currentMillis()) {
        guard !isUITestMode else { return }

        let protectedAlarmId: Int? = {
            if isPresentingAlert, let activeId = activeAlertViewModel?.uiState.alarmId, activeId >= 0 {
                return activeId
            }
            if let persisted = sessionStore.loadSession(), persisted.active, persisted.alarmId >= 0 {
                return persisted.alarmId
            }
            return nil
        }()

        let activeAlarms = repository.getActiveAlarms()
        var alarmsToPersist: [AlarmItem] = []
        var alarmsToSchedule: [AlarmItem] = []

        for alarm in activeAlarms {
            // Never disable or strip follow-ups from an alarm with an active session or inside its 95s ringing grace window
            let isProtectedBySession = (alarm.id == protectedAlarmId)
            let isInSnoozeGraceWindow = alarm.snoozeTriggerMillis.map {
                nowMillis >= $0 && (nowMillis - $0) < IOSAlarmSchedulerImpl.postTriggerWindowMillis
            } ?? false
            let isInOneShotGraceWindow = alarm.explicitTriggerMillis.map {
                alarm.repeatDays.isEmpty && nowMillis >= $0 && (nowMillis - $0) < IOSAlarmSchedulerImpl.postTriggerWindowMillis
            } ?? false

            if isProtectedBySession || isInSnoozeGraceWindow || isInOneShotGraceWindow {
                alarmsToSchedule.append(alarm)
                continue
            }

            let pendingSnooze = alarm.snoozeTriggerMillis.flatMap { $0 > nowMillis ? $0 : nil }
            let hadExpiredSnooze = alarm.snoozeTriggerMillis != nil && pendingSnooze == nil
            let normalized = hadExpiredSnooze ? alarm.copyWith(snoozeTriggerMillis: .some(nil)) : alarm

            if normalized.repeatDays.isEmpty {
                let isExpired = (normalized.isOneShotExpired(nowMillis: nowMillis)
                    || (hadExpiredSnooze && normalized.explicitTriggerMillis == nil))
                    && pendingSnooze == nil
                if isExpired {
                    alarmsToPersist.append(normalized.copyWith(isEnabled: false, snoozeTriggerMillis: .some(nil)))
                } else if normalized.explicitTriggerMillis == nil && pendingSnooze == nil {
                    let withExplicit = normalized.copyWith(
                        explicitTriggerMillis: .some(normalized.getNextTriggerMillis(fromMillis: nowMillis))
                    )
                    alarmsToPersist.append(withExplicit)
                    alarmsToSchedule.append(withExplicit)
                } else {
                    if normalized != alarm {
                        alarmsToPersist.append(normalized)
                    }
                    alarmsToSchedule.append(normalized)
                }
            } else {
                let needsRecalc = normalized.explicitTriggerMillis == nil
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
                guard let self, !self.isPresentingAlert else { return }
                self.rescheduleAllActiveAlarmsOnTimeChange()
            }
        }
        let tzObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemTimeZoneDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isPresentingAlert else { return }
                self.rescheduleAllActiveAlarmsOnTimeChange()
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

    internal func checkForegroundDueAlarms(
        nowDate: Date = Date(),
        catchUpWindowMillis: Int64 = 5_000
    ) {
        guard !isPresentingAlert else { return }
        let nowMillis = Int64((nowDate.timeIntervalSince1970 * 1000.0).rounded())
        let cal = AlarmItem.gregorianCalendar()
        let nowComps = cal.dateComponents([.hour, .minute, .second], from: nowDate)
        guard let curHour = nowComps.hour,
              let curMinute = nowComps.minute else {
            return
        }
        let curSecond = nowComps.second ?? 0

        for alarm in repository.getActiveAlarms() {
            if let snooze = alarm.snoozeTriggerMillis,
               nowMillis >= snooze,
               (nowMillis - snooze) <= catchUpWindowMillis {
                let key = "snooze_\(alarm.id)_\(snooze / 60_000)"
                if !triggeredAlarmKeys.contains(key) {
                    insertTriggeredAlarmKey(key)
                    presentAlarmSession(alarm: alarm, initialStage: .ringing, playAudio: true)
                    return
                }
            }

            if alarm.repeatDays.isEmpty {
                if let explicit = alarm.explicitTriggerMillis {
                    guard nowMillis >= explicit, (nowMillis - explicit) <= catchUpWindowMillis else { continue }
                    let minuteBucket = explicit / 60_000
                    let key = "alarm_\(alarm.id)_\(minuteBucket)"
                    if !triggeredAlarmKeys.contains(key) {
                        insertTriggeredAlarmKey(key)
                        presentAlarmSession(alarm: alarm, initialStage: .ringing, playAudio: true)
                        return
                    }
                } else {
                    guard curSecond <= 5, alarm.hour == curHour, alarm.minute == curMinute else { continue }
                    let minuteBucket = Int64(nowDate.timeIntervalSince1970) / 60
                    let key = "alarm_\(alarm.id)_\(minuteBucket)"
                    if !triggeredAlarmKeys.contains(key) {
                        insertTriggeredAlarmKey(key)
                        presentAlarmSession(alarm: alarm, initialStage: .ringing, playAudio: true)
                        return
                    }
                }
            } else {
                // Skip if explicitly scheduled for a future occurrence (e.g. already advanced today)
                if let explicit = alarm.explicitTriggerMillis, explicit > nowMillis {
                    continue
                }
                // Check both today and yesterday so repeating alarms scheduled just before midnight
                // (e.g. 23:59 Mon) are still caught within catchUpWindowMillis after midnight (e.g. 00:00:30 Tue).
                var candidateDates: [Date] = [nowDate]
                if let yesterday = cal.date(byAdding: .day, value: -1, to: nowDate) {
                    candidateDates.append(yesterday)
                }
                var matchedScheduledMillis: Int64?
                for candidateDate in candidateDates {
                    let candComps = cal.dateComponents([.year, .month, .day, .weekday], from: candidateDate)
                    guard let candWeekday = candComps.weekday,
                          alarm.repeatDays.contains(candWeekday) else {
                        continue
                    }
                    var dayComps = DateComponents()
                    dayComps.year = candComps.year
                    dayComps.month = candComps.month
                    dayComps.day = candComps.day
                    dayComps.hour = alarm.hour
                    dayComps.minute = alarm.minute
                    dayComps.second = 0
                    guard let scheduledDate = cal.date(from: dayComps) else { continue }
                    let scheduledMillis = Int64((scheduledDate.timeIntervalSince1970 * 1000.0).rounded())
                    if nowMillis >= scheduledMillis && (nowMillis - scheduledMillis) <= catchUpWindowMillis {
                        matchedScheduledMillis = scheduledMillis
                        break
                    }
                }
                guard let scheduledMillis = matchedScheduledMillis else { continue }

                let minuteBucket = scheduledMillis / 60_000
                let key = "alarm_\(alarm.id)_\(minuteBucket)"
                if !triggeredAlarmKeys.contains(key) {
                    insertTriggeredAlarmKey(key)
                    presentAlarmSession(alarm: alarm, initialStage: .ringing, playAudio: true)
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
        // Swiping/clearing a notification in Notification Center or Lock Screen must NEVER trigger ringing
        // or plant a dormant RINGING session in UserDefaults!
        if actionIdentifier == UNNotificationDismissActionIdentifier {
            return
        }

        guard let alarm = resolveAlarm(from: userInfo) else { return }

        if actionIdentifier == IOSAlarmSchedulerImpl.actionSnoozeIdentifier {
            let snoozeTime = AlarmItem.currentMillis() + 5 * 60_000
            let snoozeItem = alarm.copyWith(isEnabled: true, snoozeTriggerMillis: .some(snoozeTime))
            repository.saveAlarm(snoozeItem)
            scheduler.scheduleSnooze(snoozeItem, triggerMillis: snoozeTime)

            let matchesActiveAlert = isPresentingAlert && (activeAlertViewModel?.uiState.alarmId == alarm.id)
            let matchesPersistedSession = sessionStore.loadSession()?.alarmId == alarm.id
            if matchesActiveAlert || matchesPersistedSession {
                finishSession()
            } else {
                alarmViewModel?.loadAlarms()
            }
        } else if actionIdentifier == IOSAlarmSchedulerImpl.actionStartWirdIdentifier {
            presentAlarmSession(alarm: alarm, initialStage: .mushafReading, playAudio: false)
        } else if actionIdentifier == UNNotificationDefaultActionIdentifier {
            if isPresentingAlert,
               let active = activeAlertViewModel?.uiState,
               active.alarmId == alarm.id,
               active.stage == .mushafReading {
                return
            }
            // If the app was terminated in background while reading the Mushaf and the user taps
            // an escape reminder, resume silently in .mushafReading instead of re-ringing loudly!
            if let persisted = sessionStore.loadSession(),
               persisted.active,
               persisted.alarmId == alarm.id,
               persisted.stage == AlarmSessionStore.stageMushafReading {
                presentAlarmSession(alarm: alarm, initialStage: .mushafReading, playAudio: false)
                return
            }
            presentAlarmSession(alarm: alarm, initialStage: .ringing, playAudio: true)
        }
    }

    private func resolveAlarm(from userInfo: [AnyHashable: Any]) -> AlarmItem? {
        guard let alarmId = userInfo["alarmId"] as? Int else { return nil }
        if let stored = repository.getAlarmById(alarmId) {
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
