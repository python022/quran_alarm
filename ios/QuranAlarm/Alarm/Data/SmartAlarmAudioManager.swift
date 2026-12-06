import AVFoundation
import AudioToolbox
import Combine
import Foundation

public enum AudioPlaybackState: Equatable {
    case idle
    case blaring
    case stopped
}

/// Smart audio & vibration manager for Quran Alarm on iOS.
/// Uses AVAudioSession (.playback) so in-app ringing overrides the iPhone hardware mute switch.
public final class SmartAlarmAudioManager: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published public private(set) var playbackState: AudioPlaybackState = .idle

    private static let sessionCountLock = NSLock()
    private static var activeSessionOwners = 0

    private var audioPlayer: AVAudioPlayer?
    private var vibrationTimer: Timer?
    private var previewTimerWorkItem: DispatchWorkItem?
    private var previewCompletion: (() -> Void)?
    private var playbackGeneration: UInt64 = 0
    private var targetVolumePercent: Int = 100
    private var isAlarmMode: Bool = false
    private var isVibrationRequested: Bool = false
    private var ownsAudioSession: Bool = false
    private var interruptedWhileAlarmActive: Bool = false
    private var audioSessionObservers: [NSObjectProtocol] = []

    public override init() {
        super.init()
        registerAudioSessionObservers()
    }

    deinit {
        for observer in audioSessionObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        stopAlarm()
    }

    public func startAlarm(
        soundUriString: String?,
        volumeLevel: Int = 100,
        isVibrationEnabled: Bool = true
    ) {
        stopAlarm()
        playbackGeneration &+= 1
        targetVolumePercent = min(max(volumeLevel, 1), 100)
        isAlarmMode = true
        isVibrationRequested = isVibrationEnabled
        interruptedWhileAlarmActive = false

        configurePlaybackAudioSession()

        let url = AlarmSoundPresets.resolveAudioURL(for: soundUriString)
            ?? AlarmSoundPresets.resolveAudioURL(for: AlarmSoundPresets.uriQuranAlert)

        if let audioURL = url, let player = try? AVAudioPlayer(contentsOf: audioURL) {
            player.delegate = self
            player.numberOfLoops = -1
            player.volume = Float(targetVolumePercent) / 100.0
            player.prepareToPlay()
            if player.play() {
                audioPlayer = player
                playbackState = .blaring
            } else {
                playFallbackSystemTone()
            }
        } else {
            playFallbackSystemTone()
        }

        if isVibrationEnabled {
            startVibrationLoop()
        }
    }

    public func updateVolume(_ volumeLevel: Int) {
        targetVolumePercent = min(max(volumeLevel, 1), 100)
        audioPlayer?.volume = Float(targetVolumePercent) / 100.0
    }

    public func previewSound(
        soundUriString: String?,
        volumeLevel: Int = 80,
        durationMs: Int64? = nil,
        onError: @escaping () -> Void = {},
        onComplete: @escaping () -> Void = {}
    ) {
        stopAlarm()
        playbackGeneration &+= 1
        let generation = playbackGeneration
        targetVolumePercent = min(max(volumeLevel, 1), 100)
        isAlarmMode = false
        isVibrationRequested = false
        interruptedWhileAlarmActive = false

        configurePlaybackAudioSession()

        guard let audioURL = AlarmSoundPresets.resolveAudioURL(for: soundUriString)
            ?? AlarmSoundPresets.resolveAudioURL(for: AlarmSoundPresets.uriQuranAlert) else {
            onError()
            onComplete()
            return
        }

        do {
            let player = try AVAudioPlayer(contentsOf: audioURL)
            player.delegate = self
            player.numberOfLoops = 0
            player.volume = Float(targetVolumePercent) / 100.0
            player.prepareToPlay()

            guard player.play() else {
                stopAlarm()
                onError()
                onComplete()
                return
            }

            audioPlayer = player
            previewCompletion = onComplete
            playbackState = .blaring

            if let durationMs, durationMs > 0 {
                let workItem = DispatchWorkItem { [weak self] in
                    guard let self, self.playbackGeneration == generation else { return }
                    let completion = self.previewCompletion
                    self.stopAlarm()
                    completion?()
                }
                previewTimerWorkItem = workItem
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + Double(durationMs) / 1000.0,
                    execute: workItem
                )
            }
        } catch {
            stopAlarm()
            onError()
            onComplete()
        }
    }

    public func stopAlarm() {
        playbackGeneration &+= 1
        previewTimerWorkItem?.cancel()
        previewTimerWorkItem = nil
        previewCompletion = nil
        isAlarmMode = false
        isVibrationRequested = false
        interruptedWhileAlarmActive = false

        vibrationTimer?.invalidate()
        vibrationTimer = nil

        if let player = audioPlayer {
            player.stop()
            player.delegate = nil
        }
        audioPlayer = nil

        releasePlaybackAudioSessionIfOwned()
        playbackState = .stopped
    }

    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard player === audioPlayer else { return }
        let completion = previewCompletion
        stopAlarm()
        completion?()
    }

    private func registerAudioSessionObservers() {
        let interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            self?.handleAudioInterruption(notification)
        }
        let routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            self?.handleAudioRouteChange(notification)
        }
        audioSessionObservers = [interruptionObserver, routeObserver]
    }

    private func handleAudioInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }
        switch type {
        case .began:
            if isAlarmMode && playbackState == .blaring {
                interruptedWhileAlarmActive = true
                audioPlayer?.pause()
                vibrationTimer?.invalidate()
                vibrationTimer = nil
            }
        case .ended:
            if interruptedWhileAlarmActive && isAlarmMode && playbackState == .blaring {
                interruptedWhileAlarmActive = false
                let session = AVAudioSession.sharedInstance()
                try? session.setCategory(.playback, mode: .default, options: [.duckOthers])
                try? session.setActive(true)
                audioPlayer?.play()
                if isVibrationRequested {
                    startVibrationLoop()
                }
            }
        @unknown default:
            break
        }
    }

    private func handleAudioRouteChange(_ notification: Notification) {
        guard isAlarmMode && playbackState == .blaring,
              let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
            return
        }
        if reason == .oldDeviceUnavailable {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .default, options: [.duckOthers])
            try? session.setActive(true)
            audioPlayer?.play()
        }
    }

    private func configurePlaybackAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.duckOthers])
        try? session.setActive(true)
        if !ownsAudioSession {
            ownsAudioSession = true
            Self.sessionCountLock.lock()
            Self.activeSessionOwners += 1
            Self.sessionCountLock.unlock()
        }
    }

    private func releasePlaybackAudioSessionIfOwned() {
        guard ownsAudioSession else { return }
        ownsAudioSession = false
        Self.sessionCountLock.lock()
        Self.activeSessionOwners = max(0, Self.activeSessionOwners - 1)
        let shouldDeactivate = Self.activeSessionOwners == 0
        Self.sessionCountLock.unlock()
        if shouldDeactivate {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func playFallbackSystemTone() {
        AudioServicesPlaySystemSound(1005)
        playbackState = .blaring
    }

    private func startVibrationLoop() {
        vibrationTimer?.invalidate()
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        let timer = Timer(timeInterval: 1.2, repeats: true) { _ in
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
        RunLoop.main.add(timer, forMode: .common)
        vibrationTimer = timer
    }
}
