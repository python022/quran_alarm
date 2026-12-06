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

        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        let uiTestMode = args.contains("-UITestMode")
        let resetState = args.contains("-UITestResetState")
        #else
        let uiTestMode = false
        let resetState = false
        #endif

        let repo = AlarmRepositoryImpl()
        let sessionStore = AlarmSessionStore()
        if resetState {
            repo.clearAll()
            sessionStore.clearSession()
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
            isUITestMode: uiTestMode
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
                    sessionCoordinator.restoreActiveSessionIfNeeded()
                    sessionCoordinator.rescheduleAllActiveAlarmsOnTimeChange()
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
