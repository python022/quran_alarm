import AVFoundation
import XCTest
@testable import QuranAlarm

final class AudioAssetsIntegrityTests: XCTestCase {

    func testAllBundledM4AAssetsPlayableAndCalmToneRemoved() throws {
        let presets: [String?] = [
            nil,
            AlarmSoundPresets.uriAdhanFajr,
            AlarmSoundPresets.uriEidTakbeer,
            AlarmSoundPresets.uriQuranAlert
        ]

        XCTAssertFalse(AlarmSoundPresets.presetOptions.contains { $0.title == "نغمة هادئة" })
        XCTAssertEqual(AlarmSoundPresets.getTitleForUri("builtin://calm_tone"), "النغمة الافتراضية")

        for uri in presets {
            let url = AlarmSoundPresets.resolveAudioURL(for: uri, bundle: .main)
            XCTAssertNotNil(url, "Missing bundled audio for preset \(uri ?? "default")")
            if let url {
                let player = try AVAudioPlayer(contentsOf: url)
                XCTAssertGreaterThan(player.duration, 1.0, "Bundled audio duration invalid for \(url.lastPathComponent)")
            }
        }

        // Legacy saved calm_tone falls back safely to quran_alert without crashing
        XCTAssertNotNil(AlarmSoundPresets.resolveAudioURL(for: "builtin://calm_tone", bundle: .main))

        XCTAssertNil(AlarmSoundPresets.resolveAudioURL(for: "https://example.com/alarm.mp3", bundle: .main))
        XCTAssertNil(AlarmSoundPresets.resolveAudioURL(for: "http://example.com/alarm.mp3", bundle: .main))
        XCTAssertNil(AlarmSoundPresets.resolveAudioURL(for: "ftp://example.com/alarm.mp3", bundle: .main))
    }

    func testAllNotificationCAFTonesExistAndAreUnder30Seconds() throws {
        let presets = [
            AlarmSoundPresets.uriAdhanFajr,
            AlarmSoundPresets.uriEidTakbeer,
            AlarmSoundPresets.uriQuranAlert
        ]

        for uri in presets {
            let cafName = try XCTUnwrap(AlarmSoundPresets.notificationSoundFileName(for: uri))
            let baseName = cafName.replacingOccurrences(of: ".caf", with: "")
            let url = Bundle.main.url(forResource: baseName, withExtension: "caf")
                ?? Bundle.main.url(forResource: baseName, withExtension: "caf", subdirectory: "Sounds")
            XCTAssertNotNil(url, "Missing notification tone \(cafName) in bundle")
            if let url {
                let player = try AVAudioPlayer(contentsOf: url)
                XCTAssertGreaterThan(player.duration, 1.0)
                XCTAssertLessThan(player.duration, 30.0, "\(cafName) must be under Apple's 30s notification limit")
            }
        }
    }
}
