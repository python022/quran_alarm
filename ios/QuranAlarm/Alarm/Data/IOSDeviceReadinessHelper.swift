import AVFoundation
import Foundation
import UIKit
import UserNotifications

public struct IOSDeviceReadinessStatus: Equatable {
    public let isNotificationsAuthorized: Bool
    public let isSoundEnabled: Bool
    public let isTimeSensitiveEnabled: Bool
    public let isTimeSensitiveSupported: Bool
    public let isOutputVolumeLow: Bool
    public let authorizationDetermined: Bool

    public var needsAttention: Bool {
        !isNotificationsAuthorized
            || !isSoundEnabled
            || (isTimeSensitiveSupported && !isTimeSensitiveEnabled)
            || isOutputVolumeLow
    }

    public init(
        isNotificationsAuthorized: Bool = true,
        isSoundEnabled: Bool = true,
        isTimeSensitiveEnabled: Bool = true,
        isTimeSensitiveSupported: Bool = true,
        isOutputVolumeLow: Bool = false,
        authorizationDetermined: Bool = false
    ) {
        self.isNotificationsAuthorized = isNotificationsAuthorized
        self.isSoundEnabled = isSoundEnabled
        self.isTimeSensitiveEnabled = isTimeSensitiveEnabled
        self.isTimeSensitiveSupported = isTimeSensitiveSupported
        self.isOutputVolumeLow = isOutputVolumeLow
        self.authorizationDetermined = authorizationDetermined
    }
}

public enum IOSDeviceReadinessHelper {
    public static func fetchReadinessStatus() async -> IOSDeviceReadinessStatus {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-UITestMode") || args.contains("-UITestSkipSystemPrompts") {
            return IOSDeviceReadinessStatus(
                isNotificationsAuthorized: true,
                isSoundEnabled: true,
                isTimeSensitiveEnabled: true,
                isTimeSensitiveSupported: true,
                isOutputVolumeLow: false,
                authorizationDetermined: true
            )
        }

        let outputVolumeLow = AVAudioSession.sharedInstance().outputVolume < 0.25

        return await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                let authorized = settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional
                let soundOk = settings.soundSetting == .enabled
                let timeSensitiveSupported: Bool
                let timeSensitiveOk: Bool
                if #available(iOS 15.0, *) {
                    timeSensitiveSupported = settings.timeSensitiveSetting != .notSupported
                    timeSensitiveOk = !timeSensitiveSupported || settings.timeSensitiveSetting == .enabled
                } else {
                    timeSensitiveSupported = false
                    timeSensitiveOk = true
                }
                let determined = settings.authorizationStatus != .notDetermined
                continuation.resume(
                    returning: IOSDeviceReadinessStatus(
                        isNotificationsAuthorized: authorized,
                        isSoundEnabled: soundOk,
                        isTimeSensitiveEnabled: timeSensitiveOk,
                        isTimeSensitiveSupported: timeSensitiveSupported,
                        isOutputVolumeLow: outputVolumeLow,
                        authorizationDetermined: determined
                    )
                )
            }
        }
    }

    @MainActor
    public static func openAppNotificationSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
