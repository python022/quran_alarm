import AVFoundation
import Darwin
import Foundation

public struct ImportedAudioResult {
    public let copiedURL: URL?
    public let notificationCAFURL: URL?
    public let uriString: String
    public let displayName: String
}

/// Centralized storage and security-validation helper for custom alarm sound files.
/// Stores full-length imported audio in Application Support (`custom_sounds`) up to 15 MB using
/// container-independent relative URIs (`custom://alarm_sound_<UUID>.<ext>`), and generates a <= 28s
/// Linear PCM `.caf` notification sound in `Library/Sounds` with lock-screen-safe file protection.
public enum CustomSoundStorage {
    public static let customScheme = "custom"
    public static let customSoundsDirName = "custom_sounds"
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

    /// Formats a portable, case-safe custom sound URI (`custom:///alarm_sound_<uuid>.<ext>`)
    /// with an empty host so RFC 3986 host lowercasing never mismatches case-sensitive iOS APFS.
    public static func customSoundURI(forFileName fileName: String) -> String {
        "\(customScheme):///\(fileName)"
    }

    public static func notificationCAFFileName(forAudioFileURL url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        return "\(stem)_notif.caf"
    }

    /// Validates a single-segment managed custom sound file name (`alarm_sound_<ID>.<ext>`).
    private static func isValidManagedSoundFileName(_ name: String) -> Bool {
        guard !name.isEmpty,
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains(".."),
              name.hasPrefix("alarm_sound_") else {
            return false
        }
        let ext = (name as NSString).pathExtension.lowercased()
        let stem = (name as NSString).deletingPathExtension
        return stem.count > "alarm_sound_".count && allowedExtensions.contains(ext)
    }

    /// Extracts a validated custom sound file name from either:
    /// 1. Container-independent `custom://alarm_sound_<UUID>.<ext>` URIs, or
    /// 2. Legacy `file://.../custom_sounds/alarm_sound_<UUID>.<ext>` URIs (automatically surviving
    ///    iOS Application Container UUID changes across App Store / TestFlight / Xcode updates),
    /// while strictly rejecting path traversal (`..`), query strings, fragments, and external paths.
    public static func extractSafeCustomFileName(
        from uriString: String,
        fileManager: FileManager = .default,
        customSoundsDirOverride: URL? = nil
    ) -> String? {
        guard !uriString.contains(".."),
              let comps = URLComponents(string: uriString),
              comps.query == nil,
              comps.fragment == nil,
              let scheme = comps.scheme?.lowercased() else {
            return nil
        }

        if scheme == customScheme {
            let hostPart = comps.host ?? ""
            let pathPart = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let candidate: String
            if !hostPart.isEmpty && pathPart.isEmpty {
                candidate = hostPart
            } else if hostPart.isEmpty && !pathPart.isEmpty {
                candidate = pathPart
            } else {
                return nil
            }
            return isValidManagedSoundFileName(candidate) ? candidate : nil
        }

        if scheme == "file" {
            guard comps.host == nil || comps.host?.isEmpty == true,
                  let parsed = comps.url else {
                return nil
            }
            let rawComponents = parsed.pathComponents
            guard !rawComponents.contains("..") else { return nil }

            let dirURL = customSoundsDirectory(
                fileManager: fileManager,
                customSoundsDirOverride: customSoundsDirOverride
            ).standardizedFileURL.resolvingSymlinksInPath()
            let targetURL = parsed.standardizedFileURL.resolvingSymlinksInPath()
            let prefix = dirURL.path.hasSuffix("/") ? dirURL.path : dirURL.path + "/"

            if targetURL.path.hasPrefix(prefix) {
                let rel = String(targetURL.path.dropFirst(prefix.count))
                guard isValidManagedSoundFileName(rel) else { return nil }
                return rel
            }

            // Rebase legacy container-bound file://.../custom_sounds/alarm_sound_<UUID>.<ext> across updates
            let count = rawComponents.count
            if count >= 2,
               rawComponents[count - 2] == customSoundsDirName,
               isValidManagedSoundFileName(rawComponents[count - 1]) {
                return rawComponents[count - 1]
            }
        }

        return nil
    }

    /// Normalizes legacy container-bound `file://` or legacy `custom://` URIs into portable `custom:///` URIs,
    /// preserves recognized built-in presets, and rejects untrusted/external URIs (returning `nil`).
    public static func canonicalizeCustomSoundURI(_ uriString: String?) -> String? {
        guard let uriString else { return nil }
        if uriString == AlarmSoundPresets.uriDefault
            || AlarmSoundPresets.presetOptions.contains(where: { $0.uriString == uriString }) {
            return uriString
        }
        if let fileName = extractSafeCustomFileName(from: uriString), isValidManagedSoundFileName(fileName) {
            return customSoundURI(forFileName: fileName)
        }
        return nil
    }

    public static func resolveSafeCustomSoundURL(
        uriString: String,
        fileManager: FileManager = .default,
        customSoundsDirOverride: URL? = nil
    ) -> URL? {
        guard let safeFileName = extractSafeCustomFileName(
            from: uriString,
            fileManager: fileManager,
            customSoundsDirOverride: customSoundsDirOverride
        ) else {
            return nil
        }

        let dirURL = customSoundsDirectory(
            fileManager: fileManager,
            customSoundsDirOverride: customSoundsDirOverride
        ).standardizedFileURL.resolvingSymlinksInPath()
        let targetURL = dirURL.appendingPathComponent(safeFileName).standardizedFileURL.resolvingSymlinksInPath()
        let prefix = dirURL.path.hasSuffix("/") ? dirURL.path : dirURL.path + "/"

        guard targetURL.path.hasPrefix(prefix), fileManager.fileExists(atPath: targetURL.path) else {
            return nil
        }
        return targetURL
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

    public static func applyOfflineAndLockScreenAttributes(to url: URL, excludeFromBackup: Bool = true, fileManager: FileManager = .default) {
        try? fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        if excludeFromBackup {
            var mutableURL = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? mutableURL.setResourceValues(values)
        }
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
            applyOfflineAndLockScreenAttributes(to: dir, excludeFromBackup: true, fileManager: fileManager)
            applyOfflineAndLockScreenAttributes(to: libSoundsDir, excludeFromBackup: true, fileManager: fileManager)
        } catch {
            return nil
        }

        let ext = sourceURL.pathExtension.lowercased()
        let safeExt = allowedExtensions.contains(ext) ? ext : "m4a"
        let baseName = "alarm_sound_\(UUID().uuidString.lowercased())"
        let fileName = "\(baseName).\(safeExt)"
        let targetURL = dir.appendingPathComponent(fileName)
        let targetCAFURL = libSoundsDir.appendingPathComponent("\(baseName)_notif.caf")

        do {
            // Fast pre-check when metadata is available; authoritative symlink/regular-file/size
            // enforcement happens atomically inside copyFileWithSizeLimit via open(O_NOFOLLOW) + fstat.
            let values = try? sourceURL.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                return nil
            }
            if let fileSize = values?.fileSize, Int64(fileSize) > maxCustomAudioBytes {
                return nil
            }
            let copiedSize = try copyFileWithSizeLimit(
                from: sourceURL,
                to: targetURL,
                maxBytes: maxCustomAudioBytes,
                fileManager: fileManager
            )
            guard copiedSize > 0, copiedSize <= maxCustomAudioBytes, isPlayableAudioFile(targetURL) else {
                try? fileManager.removeItem(at: targetURL)
                return nil
            }

            applyOfflineAndLockScreenAttributes(to: targetURL, excludeFromBackup: true, fileManager: fileManager)

            let createdCAF = convertToNotificationCAF(from: targetURL, to: targetCAFURL)
            if createdCAF {
                applyOfflineAndLockScreenAttributes(to: targetCAFURL, excludeFromBackup: true, fileManager: fileManager)
            } else {
                try? fileManager.removeItem(at: targetCAFURL)
            }

            let rawName = sourceURL.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = rawName.isEmpty ? fallbackDisplayName : rawName
            return ImportedAudioResult(
                copiedURL: targetURL,
                notificationCAFURL: createdCAF ? targetCAFURL : nil,
                uriString: customSoundURI(forFileName: fileName),
                displayName: displayName
            )
        } catch {
            try? fileManager.removeItem(at: targetURL)
            try? fileManager.removeItem(at: targetCAFURL)
            return nil
        }
    }

    /// Atomically opens [sourceURL] with `O_RDONLY | O_NOFOLLOW`, validates via `fstat` that the open
    /// descriptor is a regular file (`S_IFREG`) within [maxBytes], and streams it into [destinationURL]
    /// in 64 KB chunks. Eliminates symlink TOCTOU races and works reliably with iOS File Providers.
    private static func copyFileWithSizeLimit(
        from sourceURL: URL,
        to destinationURL: URL,
        maxBytes: Int64,
        fileManager: FileManager
    ) throws -> Int64 {
        let fd = sourceURL.withUnsafeFileSystemRepresentation { pathPtr -> Int32 in
            guard let pathPtr else { return -1 }
            return Darwin.open(pathPtr, O_RDONLY | O_NOFOLLOW)
        }
        guard fd >= 0 else {
            throw NSError(
                domain: "CustomSoundStorage",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Refused to open symlink or unreadable audio source"]
            )
        }
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            Darwin.close(fd)
            throw NSError(
                domain: "CustomSoundStorage",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Audio source is not a regular file"]
            )
        }
        if st.st_size > maxBytes {
            Darwin.close(fd)
            throw NSError(
                domain: "CustomSoundStorage",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Audio file exceeds max size limit"]
            )
        }

        let reader = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? reader.close() }

        guard fileManager.createFile(atPath: destinationURL.path, contents: nil) else {
            throw NSError(domain: "CustomSoundStorage", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create destination file"])
        }
        let writer = try FileHandle(forWritingTo: destinationURL)
        defer { try? writer.close() }

        var totalBytes: Int64 = 0
        let chunkSize = 64 * 1024
        while true {
            let chunk: Data
            if #available(iOS 13.4, *) {
                chunk = try reader.read(upToCount: chunkSize) ?? Data()
            } else {
                chunk = reader.readData(ofLength: chunkSize)
            }
            if chunk.isEmpty { break }
            totalBytes += Int64(chunk.count)
            if totalBytes > maxBytes {
                throw NSError(domain: "CustomSoundStorage", code: 2, userInfo: [NSLocalizedDescriptionKey: "Audio file exceeds max size limit"])
            }
            if #available(iOS 13.4, *) {
                try writer.write(contentsOf: chunk)
            } else {
                writer.write(chunk)
            }
        }
        return totalBytes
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

        let referencedFileNames = Set(
            referencedUriStrings.compactMap {
                extractSafeCustomFileName(
                    from: $0,
                    fileManager: fileManager,
                    customSoundsDirOverride: customSoundsDirOverride
                )
            }
        )
        let referencedCAFNames = Set(
            referencedFileNames.map { fileName -> String in
                let stem = (fileName as NSString).deletingPathExtension
                return "\(stem)_notif.caf"
            }
        )

        if fileManager.fileExists(atPath: dir.path),
           let contents = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey]
           ) {
            for fileURL in contents {
                let fileName = fileURL.lastPathComponent
                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                guard values?.isRegularFile == true else { continue }
                let modDate = values?.contentModificationDate ?? now
                if !referencedFileNames.contains(fileName) && now.timeIntervalSince(modDate) >= minAge {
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
