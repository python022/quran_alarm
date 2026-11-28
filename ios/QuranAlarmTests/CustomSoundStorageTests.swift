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

    func testImportAudioCopiesFileAndGeneratesTrimmedNotificationCAF() throws {
        let wavURL = sourceDir.appendingPathComponent("long_adhan.wav")
        try writeSyntheticWAV(to: wavURL, durationSeconds: 32.0)

        let imported = CustomSoundStorage.importAudio(
            from: wavURL,
            customSoundsDirOverride: customDir,
            librarySoundsDirOverride: libSoundsDir
        )
        let result = try XCTUnwrap(imported)
        XCTAssertEqual(result.displayName, "long_adhan")
        let copiedURL = try XCTUnwrap(result.copiedURL)
        let cafURL = try XCTUnwrap(result.notificationCAFURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copiedURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cafURL.path))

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
        appendUInt32LE(16) // PCM chunk size
        appendUInt16LE(1)  // PCM format
        appendUInt16LE(1)  // Mono
        appendUInt32LE(UInt32(sampleRate))
        appendUInt32LE(UInt32(sampleRate * 2))
        appendUInt16LE(2)  // Block align
        appendUInt16LE(16) // Bits per sample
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
