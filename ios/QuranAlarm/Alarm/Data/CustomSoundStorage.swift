import AVFoundation
import Foundation

public struct ImportedAudioResult {
    public let copiedURL: URL?
    public let notificationCAFURL: URL?
    public let uriString: String
    public let displayName: String
}

/// Centralized storage and security-validation helper for custom alarm sound files.
/// Stores full-length imported audio in Application Support (`custom_sounds`) up to 15 MB,
/// and generates a <= 28s Linear PCM `.caf` notification sound in `Library/Sounds` for lock-screen delivery.
public enum CustomSoundStorage {
    public static let customSoundsDirName = "custom_sounds"
    public static let customSoundURIScheme = "custom_sound://"
    public static let maxCustomAudioBytes: Int64 = 15 * 1024 * 1024
    public static let maxNotificationDurationSeconds: Double = 28.0
    public static let notificationFadeStartSeconds: Double = 26.5
    public static let defaultOrphanGraceInterval: TimeInterval = 3600

    private static let allowedExtensions: Set<String> = [
        "m4a", "mp3", "wav", "caf", "aac", "aiff", "aif"
    ]

    public static func customSoundsDirectory(
        fileManager: FileManager = .default,
        customSoundsDirOverride: URL? = nil
    ) -> URL {
        if let customSoundsDirOverride {
            return customSoundsDirOverride
        }
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent(customSoundsDirName, isDirectory: true)
    }

    public static func librarySoundsDirectory(
        fileManager: FileManager = .default,
        librarySoundsDirOverride: URL? = nil
    ) -> URL {
        if let librarySoundsDirOverride {
            return librarySoundsDirOverride
        }
        let library = fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return library.appendingPathComponent("Sounds", isDirectory: true)
    }

    public static func notificationCAFFileName(forAudioFileURL url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        return "\(stem)_notif.caf"
    }

    public static func resolveSafeCustomSoundURL(
        uriString: String,
        fileManager: FileManager = .default,
        customSoundsDirOverride: URL? = nil
    ) -> URL? {
        let dirURL = customSoundsDirectory(
            fileManager: fileManager,
            customSoundsDirOverride: customSoundsDirOverride
        )
        let dirPath = dirURL.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = dirPath.hasSuffix("/") ? dirPath : dirPath + "/"

        // 1. Container-independent URI format (`custom_sound://<filename>`) that survives iOS app updates
        if uriString.hasPrefix(customSoundURIScheme) {
            let fileName = String(uriString.dropFirst(customSoundURIScheme.count))
            guard !fileName.isEmpty,
                  !fileName.contains("/"),
                  !fileName.contains("\\"),
                  !fileName.contains(".."),
                  !fileName.contains("?"),
                  !fileName.contains("#"),
                  fileName != "." else {
                return nil
            }
            let targetURL = dirURL.appendingPathComponent(fileName).standardizedFileURL.resolvingSymlinksInPath()
            guard targetURL.path.hasPrefix(prefix), fileManager.fileExists(atPath: targetURL.path) else {
                return nil
            }
            return targetURL
        }

        // 2. Legacy `file://` URI support + automatic container-UUID migration after app updates
        guard let parsed = URL(string: uriString),
              parsed.scheme?.lowercased() == "file",
              parsed.host == nil || parsed.host?.isEmpty == true,
              parsed.query == nil,
              parsed.fragment == nil else {
            return nil
        }

        let targetURL = parsed.standardizedFileURL.resolvingSymlinksInPath()
        if targetURL.path.hasPrefix(prefix), fileManager.fileExists(atPath: targetURL.path) {
            return targetURL
        }

        // If the iOS container UUID changed after an app update, resolve the filename inside the current custom_sounds dir
        let marker = "/\(customSoundsDirName)/"
        if let range = targetURL.path.range(of: marker) {
            let relative = String(targetURL.path[range.upperBound...])
            if !relative.isEmpty && !relative.contains("/") && !relative.contains("..") {
                let migratedURL = dirURL.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
                if migratedURL.path.hasPrefix(prefix), fileManager.fileExists(atPath: migratedURL.path) {
                    return migratedURL
                }
            }
        }
        return nil
    }

    public static func notificationSoundFileName(
        for uriString: String,
        fileManager: FileManager = .default,
        customSoundsDirOverride: URL? = nil,
        librarySoundsDirOverride: URL? = nil
    ) -> String? {
        guard let safeURL = resolveSafeCustomSoundURL(
            uriString: uriString,
            fileManager: fileManager,
            customSoundsDirOverride: customSoundsDirOverride
        ) else {
            return nil
        }
        let cafName = notificationCAFFileName(forAudioFileURL: safeURL)
        let cafURL = librarySoundsDirectory(
            fileManager: fileManager,
            librarySoundsDirOverride: librarySoundsDirOverride
        ).appendingPathComponent(cafName)
        guard fileManager.fileExists(atPath: cafURL.path) else {
            return nil
        }
        return cafName
    }

    public static func importAudio(
        from sourceURL: URL,
        fallbackDisplayName: String = "ملف صوتي مخصص",
        fileManager: FileManager = .default,
        customSoundsDirOverride: URL? = nil,
        librarySoundsDirOverride: URL? = nil
    ) -> ImportedAudioResult? {
        guard sourceURL.isFileURL else { return nil }

        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let dir = customSoundsDirectory(
            fileManager: fileManager,
            customSoundsDirOverride: customSoundsDirOverride
        )
        let libSoundsDir = librarySoundsDirectory(
            fileManager: fileManager,
            librarySoundsDirOverride: librarySoundsDirOverride
        )
        do {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: libSoundsDir, withIntermediateDirectories: true)
        } catch {
            return nil
        }

        let ext = sourceURL.pathExtension.lowercased()
        let safeExt = allowedExtensions.contains(ext) ? ext : "m4a"
        let baseName = "alarm_sound_\(UUID().uuidString)"
        let targetURL = dir.appendingPathComponent("\(baseName).\(safeExt)")
        let targetCAFURL = libSoundsDir.appendingPathComponent("\(baseName)_notif.caf")

        do {
            let values = try sourceURL.resourceValues(forKeys: [.fileSizeKey, .nameKey])
            if let fileSize = values.fileSize, Int64(fileSize) > maxCustomAudioBytes {
                return nil
            }
            try fileManager.copyItem(at: sourceURL, to: targetURL)

            let copiedAttrs = try fileManager.attributesOfItem(atPath: targetURL.path)
            let copiedSize = (copiedAttrs[.size] as? NSNumber)?.int64Value ?? 0
            guard copiedSize > 0, copiedSize <= maxCustomAudioBytes, isPlayableAudioFile(targetURL) else {
                try? fileManager.removeItem(at: targetURL)
                return nil
            }

            let createdCAF = convertToNotificationCAF(from: targetURL, to: targetCAFURL)
            if !createdCAF {
                try? fileManager.removeItem(at: targetCAFURL)
            }

            let rawName = sourceURL.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = rawName.isEmpty ? fallbackDisplayName : rawName
            return ImportedAudioResult(
                copiedURL: targetURL,
                notificationCAFURL: createdCAF ? targetCAFURL : nil,
                uriString: "\(customSoundURIScheme)\(targetURL.lastPathComponent)",
                displayName: displayName
            )
        } catch {
            try? fileManager.removeItem(at: targetURL)
            try? fileManager.removeItem(at: targetCAFURL)
            return nil
        }
    }

    /// Converts the first <= 28 seconds of [sourceURL] to 16-bit Linear PCM mono 22050 Hz `.caf`
    /// with a smooth 1.5s fade-out when longer than 26.5s.
    @discardableResult
    public static func convertToNotificationCAF(from sourceURL: URL, to destinationURL: URL) -> Bool {
        do {
            let inputFile = try AVAudioFile(forReading: sourceURL)
            let inputFormat = inputFile.processingFormat
            let inputSampleRate = inputFormat.sampleRate
            guard inputSampleRate > 0, inputFile.length > 0 else { return false }

            guard let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: 22_050,
                channels: 1,
                interleaved: true
            ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
                return false
            }

            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try? FileManager.default.removeItem(at: destinationURL)
            }

            let outputFile = try AVAudioFile(
                forWriting: destinationURL,
                settings: targetFormat.settings,
                commonFormat: .pcmFormatInt16,
                interleaved: true
            )

            let maxInputFrames = AVAudioFramePosition(maxNotificationDurationSeconds * inputSampleRate)
            var remainingInputFrames = min(inputFile.length, maxInputFrames)
            guard remainingInputFrames > 0 else { return false }

            let bufferCapacity: AVAudioFrameCount = 4096
            guard let inBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: bufferCapacity),
                  let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: bufferCapacity) else {
                return false
            }

            let targetSampleRate = targetFormat.sampleRate
            let estimatedTotalTargetFrames = min(
                Int64((Double(inputFile.length) / inputSampleRate * targetSampleRate).rounded()),
                Int64((maxNotificationDurationSeconds * targetSampleRate).rounded())
            )
            let fadeStartFrame = Int64(notificationFadeStartSeconds * targetSampleRate)
            let shouldFadeOut = estimatedTotalTargetFrames > fadeStartFrame
            let fadeSpanFrames = max(Int64(1), estimatedTotalTargetFrames - fadeStartFrame)

            var writtenFrames: Int64 = 0
            var reachedEnd = false

            while !reachedEnd {
                outBuffer.frameLength = 0
                var convError: NSError?
                let status = converter.convert(to: outBuffer, error: &convError) { inNumPackets, outStatus in
                    if remainingInputFrames <= 0 {
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    let framesToRead = AVAudioFrameCount(
                        min(Int64(inNumPackets), min(remainingInputFrames, Int64(bufferCapacity)))
                    )
                    inBuffer.frameLength = 0
                    do {
                        try inputFile.read(into: inBuffer, frameCount: framesToRead)
                    } catch {
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    if inBuffer.frameLength == 0 {
                        remainingInputFrames = 0
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    remainingInputFrames -= Int64(inBuffer.frameLength)
                    outStatus.pointee = .haveData
                    return inBuffer
                }

                if convError != nil {
                    return false
                }

                if outBuffer.frameLength > 0 {
                    if shouldFadeOut, let samples = outBuffer.int16ChannelData?[0] {
                        let count = Int(outBuffer.frameLength)
                        for idx in 0..<count {
                            let globalFrame = writtenFrames + Int64(idx)
                            if globalFrame >= fadeStartFrame {
                                let progress = min(max(Double(globalFrame - fadeStartFrame) / Double(fadeSpanFrames), 0.0), 1.0)
                                let gain = 1.0 - progress
                                samples[idx] = Int16((Double(samples[idx]) * gain).rounded())
                            }
                        }
                    }
                    try outputFile.write(from: outBuffer)
                    writtenFrames += Int64(outBuffer.frameLength)
                }

                if status == .endOfStream || status == .error {
                    reachedEnd = true
                }
            }

            return writtenFrames > 0
        } catch {
            return false
        }
    }

    public static func isPlayableAudioFile(_ url: URL) -> Bool {
        if let player = try? AVAudioPlayer(contentsOf: url), player.duration > 0 {
            return true
        }
        return false
    }

    public static func deleteIfUnused(
        uriString: String,
        stillReferenced: Bool,
        fileManager: FileManager = .default,
        customSoundsDirOverride: URL? = nil,
        librarySoundsDirOverride: URL? = nil
    ) {
        guard !stillReferenced,
              let targetURL = resolveSafeCustomSoundURL(
                uriString: uriString,
                fileManager: fileManager,
                customSoundsDirOverride: customSoundsDirOverride
              ) else {
            return
        }
        try? fileManager.removeItem(at: targetURL)
        let cafURL = librarySoundsDirectory(
            fileManager: fileManager,
            librarySoundsDirOverride: librarySoundsDirOverride
        ).appendingPathComponent(notificationCAFFileName(forAudioFileURL: targetURL))
        try? fileManager.removeItem(at: cafURL)
    }

    public static func cleanupOrphanedSounds(
        referencedUriStrings: Set<String>,
        minAge: TimeInterval = defaultOrphanGraceInterval,
        now: Date = Date(),
        fileManager: FileManager = .default,
        customSoundsDirOverride: URL? = nil,
        librarySoundsDirOverride: URL? = nil
    ) {
        let dir = customSoundsDirectory(
            fileManager: fileManager,
            customSoundsDirOverride: customSoundsDirOverride
        )
        let libSoundsDir = librarySoundsDirectory(
            fileManager: fileManager,
            librarySoundsDirOverride: librarySoundsDirOverride
        )

        let referencedURLs = referencedUriStrings.compactMap {
            resolveSafeCustomSoundURL(
                uriString: $0,
                fileManager: fileManager,
                customSoundsDirOverride: customSoundsDirOverride
            )
        }
        let referencedPaths = Set(referencedURLs.map(\.path))
        let referencedCAFNames = Set(referencedURLs.map { notificationCAFFileName(forAudioFileURL: $0) })

        if fileManager.fileExists(atPath: dir.path),
           let contents = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey]
           ) {
            for fileURL in contents {
                let resolvedPath = fileURL.standardizedFileURL.resolvingSymlinksInPath().path
                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                guard values?.isRegularFile == true else { continue }
                let modDate = values?.contentModificationDate ?? now
                if !referencedPaths.contains(resolvedPath) && now.timeIntervalSince(modDate) >= minAge {
                    try? fileManager.removeItem(at: fileURL)
                }
            }
        }

        if fileManager.fileExists(atPath: libSoundsDir.path),
           let soundFiles = try? fileManager.contentsOfDirectory(
            at: libSoundsDir,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey]
           ) {
            for cafURL in soundFiles {
                let name = cafURL.lastPathComponent
                guard name.hasPrefix("alarm_sound_"), name.hasSuffix("_notif.caf") else { continue }
                let values = try? cafURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                guard values?.isRegularFile == true else { continue }
                let modDate = values?.contentModificationDate ?? now
                if !referencedCAFNames.contains(name) && now.timeIntervalSince(modDate) >= minAge {
                    try? fileManager.removeItem(at: cafURL)
                }
            }
        }
    }
}
