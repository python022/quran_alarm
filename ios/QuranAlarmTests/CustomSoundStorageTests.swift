import AVFoundation
import XCTest
@testable import QuranAlarm

final class CustomSoundStorageTests: XCTestCase {
    private var tempRoot: URL!
    private var customDir: URL!
    private var libSoundsDir: URL!
    private var sourceDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("CustomSoundTests-\(UUID().uuidString)")
        customDir = tempRoot.appendingPathComponent("custom_sounds", isDirectory: true)
        libSoundsDir = tempRoot.appendingPathComponent("Library/Sounds", isDirectory: true)
        sourceDir = tempRoot.appendingPathComponent("sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
        try super.tearDownWithError()
    }

    func testImportAudioUsesRelativeCustomSchemeAndExcludesFromBackup() throws {
        let wavURL = sourceDir.appendingPathComponent("long_adhan.wav")
        try writeSyntheticWAV(to: wavURL, durationSeconds: 32.0)

        let imported = CustomSoundStorage.importAudio(
            from: wavURL,
            customSoundsDirOverride: customDir,
            librarySoundsDirOverride: libSoundsDir
        )
        let result = try XCTUnwrap(imported)
        XCTAssertEqual(result.displayName, "long_adhan")
        XCTAssertTrue(result.uriString.hasPrefix("custom:///alarm_sound_"), "Imported URI must use empty-host custom:/// scheme")
        let copiedURL = try XCTUnwrap(result.copiedURL)
        XCTAssertEqual(copiedURL.lastPathComponent, copiedURL.lastPathComponent.lowercased(), "Generated filename must be lowercase for case-sensitive iOS APFS")
        let cafURL = try XCTUnwrap(result.notificationCAFURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copiedURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cafURL.path))

        let resourceValues = try copiedURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(resourceValues.isExcludedFromBackup, true)

        let cafPlayer = try AVAudioPlayer(contentsOf: cafURL)
        XCTAssertGreaterThan(cafPlayer.duration, 20.0)
        XCTAssertLessThanOrEqual(cafPlayer.duration, 28.5)

        let soundName = AlarmSoundPresets.notificationSoundFileName(
            for: result.uriString,
            customSoundsDirOverride: customDir,
            librarySoundsDirOverride: libSoundsDir
        )
        XCTAssertEqual(soundName, cafURL.lastPathComponent)

        let notificationSound = AlarmSoundPresets.notificationSound(
            for: result.uriString,
            customSoundsDirOverride: customDir,
            librarySoundsDirOverride: libSoundsDir
        )
        XCTAssertNotEqual(notificationSound, .default)
    }

    func testCustomAndLegacySoundsSurviveIOSContainerUUIDChangeAcrossAppUpdate() throws {
        let containerA = tempRoot.appendingPathComponent("Containers/Data/Application/\(UUID().uuidString)")
        let customDirA = containerA.appendingPathComponent("Library/Application Support/custom_sounds", isDirectory: true)
        let libSoundsA = containerA.appendingPathComponent("Library/Sounds", isDirectory: true)

        let wav = sourceDir.appendingPathComponent("fajr_custom.wav")
        try writeSyntheticWAV(to: wav, durationSeconds: 2.0)

        let imported = try XCTUnwrap(
            CustomSoundStorage.importAudio(
                from: wav,
                customSoundsDirOverride: customDirA,
                librarySoundsDirOverride: libSoundsA
            )
        )
        let oldContainerAbsoluteFileURI = try XCTUnwrap(imported.copiedURL).absoluteString

        // Backdate files > 1 hour so orphan cleanup would delete them if unreferenced
        let oldDate = Date().addingTimeInterval(-7200)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: imported.copiedURL!.path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: imported.notificationCAFURL!.path)

        // Simulate iOS App Store / TestFlight update moving container to a brand-new UUID
        let containerB = tempRoot.appendingPathComponent("Containers/Data/Application/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: containerB.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: containerA, to: containerB)

        let customDirB = containerB.appendingPathComponent("Library/Application Support/custom_sounds", isDirectory: true)
        let libSoundsB = containerB.appendingPathComponent("Library/Sounds", isDirectory: true)

        // Both new custom:// URI and legacy file:// URI from old container must resolve cleanly in Container B
        let resolvedRelative = CustomSoundStorage.resolveSafeCustomSoundURL(
            uriString: imported.uriString,
            customSoundsDirOverride: customDirB
        )
        let resolvedLegacy = CustomSoundStorage.resolveSafeCustomSoundURL(
            uriString: oldContainerAbsoluteFileURI,
            customSoundsDirOverride: customDirB
        )
        XCTAssertNotNil(resolvedRelative)
        XCTAssertNotNil(resolvedLegacy)
        XCTAssertEqual(resolvedRelative?.standardizedFileURL.path, resolvedLegacy?.standardizedFileURL.path)

        // Orphan cleanup with legacy file:// reference must NOT delete user's custom sounds after app update!
        CustomSoundStorage.cleanupOrphanedSounds(
            referencedUriStrings: [oldContainerAbsoluteFileURI],
            minAge: 3600,
            customSoundsDirOverride: customDirB,
            librarySoundsDirOverride: libSoundsB
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: resolvedLegacy!.path))
        XCTAssertNotNil(
            CustomSoundStorage.notificationSoundFileName(
                for: oldContainerAbsoluteFileURI,
                customSoundsDirOverride: customDirB,
                librarySoundsDirOverride: libSoundsB
            )
        )
    }

    func testRejectsPathTraversalQueryFragmentsAndOversizedFiles() throws {
        let validWav = sourceDir.appendingPathComponent("short.wav")
        try writeSyntheticWAV(to: validWav, durationSeconds: 1.5)
        let imported = try XCTUnwrap(
            CustomSoundStorage.importAudio(
                from: validWav,
                customSoundsDirOverride: customDir,
                librarySoundsDirOverride: libSoundsDir
            )
        )

        XCTAssertNotNil(
            CustomSoundStorage.resolveSafeCustomSoundURL(
                uriString: imported.uriString,
                customSoundsDirOverride: customDir
            )
        )
        XCTAssertNil(
            CustomSoundStorage.resolveSafeCustomSoundURL(
                uriString: "file:///etc/passwd",
                customSoundsDirOverride: customDir
            )
        )
        XCTAssertNil(
            CustomSoundStorage.resolveSafeCustomSoundURL(
                uriString: "file://\(customDir.path)/../sources/short.wav",
                customSoundsDirOverride: customDir
            )
        )
        XCTAssertNil(
            CustomSoundStorage.resolveSafeCustomSoundURL(
                uriString: "custom://../short.wav",
                customSoundsDirOverride: customDir
            )
        )
        XCTAssertNil(
            CustomSoundStorage.resolveSafeCustomSoundURL(
                uriString: "\(imported.uriString)?token=1",
                customSoundsDirOverride: customDir
            )
        )
        XCTAssertNil(
            CustomSoundStorage.resolveSafeCustomSoundURL(
                uriString: "\(imported.uriString)#frag",
                customSoundsDirOverride: customDir
            )
        )
        XCTAssertNil(AlarmSoundPresets.resolveAudioURL(for: "https://example.com/a.mp3"))

        // Reject > 15 MB file
        let bigFile = sourceDir.appendingPathComponent("huge.wav")
        FileManager.default.createFile(atPath: bigFile.path, contents: nil)
        let handle = try FileHandle(forWritingTo: bigFile)
        try handle.truncate(atOffset: UInt64(CustomSoundStorage.maxCustomAudioBytes + 1024))
        try handle.close()

        XCTAssertNil(
            CustomSoundStorage.importAudio(
                from: bigFile,
                customSoundsDirOverride: customDir,
                librarySoundsDirOverride: libSoundsDir
            )
        )

        // Reject symbolic links on import (atomic O_NOFOLLOW)
        let symlinkURL = sourceDir.appendingPathComponent("link_to_tone.wav")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: validWav)
        XCTAssertNil(
            CustomSoundStorage.importAudio(
                from: symlinkURL,
                customSoundsDirOverride: customDir,
                librarySoundsDirOverride: libSoundsDir
            )
        )

        // Reject unmanaged filenames inside custom_sounds via file:// URI
        let unmanagedFile = customDir.appendingPathComponent("unmanaged.txt")
        FileManager.default.createFile(atPath: unmanagedFile.path, contents: Data("x".utf8))
        XCTAssertNil(
            CustomSoundStorage.extractSafeCustomFileName(
                from: unmanagedFile.absoluteString,
                customSoundsDirOverride: customDir
            )
        )

        // canonicalizeCustomSoundURI must reject untrusted URIs, preserve built-in presets, and upgrade legacy custom://
        XCTAssertNil(CustomSoundStorage.canonicalizeCustomSoundURI("https://evil.example/sound.mp3"))
        XCTAssertNil(CustomSoundStorage.canonicalizeCustomSoundURI("file:///etc/passwd"))
        XCTAssertEqual(
            CustomSoundStorage.canonicalizeCustomSoundURI(AlarmSoundPresets.uriAdhanFajr),
            AlarmSoundPresets.uriAdhanFajr
        )
        XCTAssertEqual(
            CustomSoundStorage.canonicalizeCustomSoundURI("custom://alarm_sound_abc123.m4a"),
            "custom:///alarm_sound_abc123.m4a"
        )
    }

    func testDeleteAndOrphanCleanupRemoveBothAudioAndCompanionCAF() throws {
        let wav1 = sourceDir.appendingPathComponent("keep.wav")
        let wav2 = sourceDir.appendingPathComponent("orphan.wav")
        try writeSyntheticWAV(to: wav1, durationSeconds: 1.5)
        try writeSyntheticWAV(to: wav2, durationSeconds: 1.5)

        let kept = try XCTUnwrap(
            CustomSoundStorage.importAudio(
                from: wav1,
                customSoundsDirOverride: customDir,
                librarySoundsDirOverride: libSoundsDir
            )
        )
        let orphan = try XCTUnwrap(
            CustomSoundStorage.importAudio(
                from: wav2,
                customSoundsDirOverride: customDir,
                librarySoundsDirOverride: libSoundsDir
            )
        )

        let orphanAudio = try XCTUnwrap(orphan.copiedURL)
        let orphanCAF = try XCTUnwrap(orphan.notificationCAFURL)
        let oldDate = Date().addingTimeInterval(-7200)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: orphanAudio.path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: orphanCAF.path)

        CustomSoundStorage.cleanupOrphanedSounds(
            referencedUriStrings: [kept.uriString],
            minAge: 3600,
            customSoundsDirOverride: customDir,
            librarySoundsDirOverride: libSoundsDir
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.copiedURL!.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.notificationCAFURL!.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanAudio.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanCAF.path))

        CustomSoundStorage.deleteIfUnused(
            uriString: kept.uriString,
            stillReferenced: false,
            customSoundsDirOverride: customDir,
            librarySoundsDirOverride: libSoundsDir
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.copiedURL!.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.notificationCAFURL!.path))
    }

    private func writeSyntheticWAV(to url: URL, durationSeconds: Double) throws {
        let sampleRate: Int = 22_050
        let sampleCount = max(1, Int(Double(sampleRate) * durationSeconds))
        let dataSize = sampleCount * 2
        var data = Data(capacity: 44 + dataSize)

        func appendUInt32LE(_ val: UInt32) {
            var le = val.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendUInt16LE(_ val: UInt16) {
            var le = val.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: "RIFF".utf8)
        appendUInt32LE(UInt32(36 + dataSize))
        data.append(contentsOf: "WAVEfmt ".utf8)
        appendUInt32LE(16)
        appendUInt16LE(1)
        appendUInt16LE(1)
        appendUInt32LE(UInt32(sampleRate))
        appendUInt32LE(UInt32(sampleRate * 2))
        appendUInt16LE(2)
        appendUInt16LE(16)
        data.append(contentsOf: "data".utf8)
        appendUInt32LE(UInt32(dataSize))

        for i in 0..<sampleCount {
            let sample = Int16((sin(Double(i) * 440.0 * 2.0 * .pi / Double(sampleRate)) * 8000.0))
            var le = sample.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        try data.write(to: url)
    }
}
