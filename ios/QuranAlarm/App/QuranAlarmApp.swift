import Combine
import SwiftUI

@main
public struct QuranAlarmApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var alarmViewModel: AlarmViewModel
    @StateObject private var sessionCoordinator: AlarmSessionCoordinator

    private let schedulerForLaunch: IOSAlarmSchedulerImpl?
    private let isUITestMode: Bool

    public init() {
        QuranTypography.registerFontsIfNeeded()

        let repo = AlarmRepositoryImpl()
        let sessionStore = AlarmSessionStore()

        let uiTestMode = UITestLaunchFlags.isUITestMode
        let skipSystemPrompts = UITestLaunchFlags.skipSystemPrompts
        let resetState = UITestLaunchFlags.resetState

        if resetState {
            repo.clearAll()
            sessionStore.clearSession()
        }

        if UITestLaunchFlags.seedReadingSession {
            repo.saveAlarm(
                AlarmItem(
                    id: 777,
                    hour: 5,
                    minute: 0,
                    isEnabled: true,
                    isVibrationEnabled: false,
                    label: "جلسة مستأنفة للاختبار",
                    targetPage: 1,
                    startPage: 1,
                    pageCount: 1,
                    volumeLevel: 80
                )
            )
            sessionStore.saveSession(
                PersistedAlarmSession(
                    active: true,
                    stage: AlarmSessionStore.stageMushafReading,
                    alarmId: 777,
                    label: "جلسة مستأنفة للاختبار",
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
        }

        let iosScheduler = IOSAlarmSchedulerImpl(
            isUITestMode: uiTestMode,
            activeAlarmsProvider: { repo.getActiveAlarms() }
        )
        let activeScheduler: AlarmScheduler = uiTestMode ? NoOpAlarmScheduler() : iosScheduler

        if !uiTestMode {
            iosScheduler.registerCategories()
        }

        let vm = AlarmViewModel(repository: repo, scheduler: activeScheduler)
        let coordinator = AlarmSessionCoordinator(
            repository: repo,
            scheduler: activeScheduler,
            sessionStore: sessionStore,
            isUITestMode: uiTestMode,
            disableAudioOutput: uiTestMode || skipSystemPrompts
        )
        coordinator.attachAlarmViewModel(vm)

        _alarmViewModel = StateObject(wrappedValue: vm)
        _sessionCoordinator = StateObject(wrappedValue: coordinator)
        self.schedulerForLaunch = uiTestMode ? nil : iosScheduler
        self.isUITestMode = uiTestMode
    }

    public var body: some Scene {
        WindowGroup {
            ZStack {
                AlarmListView(
                    viewModel: alarmViewModel,
                    sessionCoordinator: sessionCoordinator
                )
                .accessibilityHidden(alarmViewModel.uiState.isAddEditDialogOpen || sessionCoordinator.isPresentingAlert)
                .zIndex(0)

                if alarmViewModel.uiState.isAddEditDialogOpen {
                    AddEditAlarmView(
                        alarmToEdit: alarmViewModel.uiState.editingAlarm,
                        existingAlarmIds: Set(alarmViewModel.uiState.alarms.map(\.id)),
                        onDismiss: { alarmViewModel.dismissDialog() },
                        onSave: { saved in alarmViewModel.saveAlarm(saved) },
                        onDelete: { id in alarmViewModel.deleteAlarm(id) },
                        onPreviewAlarm: { previewConfig in
                            sessionCoordinator.presentPreview(config: previewConfig)
                        }
                    )
                    .accessibilityHidden(sessionCoordinator.isPresentingAlert)
                    .zIndex(1)
                }

                if sessionCoordinator.isPresentingAlert,
                   let alertVM = sessionCoordinator.activeAlertViewModel {
                    AlarmAlertView(
                        viewModel: alertVM,
                        onDismissFinished: {
                            sessionCoordinator.finishSession()
                        }
                    )
                    .zIndex(2)
                }
            }
            .environment(\.layoutDirection, .rightToLeft)
            .preferredColorScheme(.dark)
            .onAppear {
                if !isUITestMode {
                    schedulerForLaunch?.requestAuthorizationIfNeeded { _ in
                        alarmViewModel.refreshDeviceReadiness()
                    }
                    sessionCoordinator.handleAppDidBecomeActive()
                }
                alarmViewModel.refreshDeviceReadiness()
            }
            .onChange(of: scenePhase) { newPhase in
                switch newPhase {
                case .active:
                    alarmViewModel.refreshDeviceReadiness()
                    alarmViewModel.updateCountdown()
                    if !isUITestMode {
                        sessionCoordinator.handleAppDidBecomeActive()
                    }
                case .background:
                    sessionCoordinator.handleAppDidEnterBackground()
                default:
                    break
                }
            }
            .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in
                alarmViewModel.updateCountdown()
            }
        }
    }
}
