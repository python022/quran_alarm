import Foundation
import ImageIO
import UIKit

private final class CachedPageEntry: NSObject {
    let page: Int
    let image: UIImage
    let bytes: Int

    init(page: Int, image: UIImage, bytes: Int) {
        self.page = page
        self.image = image
        self.bytes = bytes
    }
}

private actor PageDecodeActor {
    func loadPageImage(pageNumber: Int, manager: QuranPageManager) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        return manager.getPageImageSync(pageNumber)
    }

    func preloadPages(centerPage: Int, radius: Int, manager: QuranPageManager) {
        for offset in (-radius)...radius where offset != 0 {
            guard !Task.isCancelled else { return }
            let target = QuranStructure.positiveMod(centerPage + offset - 1, 604) + 1
            _ = manager.getPageImageSync(target)
        }
    }
}

/// High-performance page image manager for the 604 Madinah Mushaf WebP pages.
/// Backed by a single-lock deterministic LRU cache with an explicit memory budget (default 32 MB),
/// automatic memory-warning eviction, and cooperative cancellation — free of NSCache AB-BA deadlocks.
public final class QuranPageManager: NSObject {
    public static let pagesAssetSubdir = "quran/pages"
    public static let estimatedPageBytes = 1260 * 2038 * 2

    private let maxCacheMemoryBytes: Int
    private let bundle: Bundle
    private let decodeActor = PageDecodeActor()
    private let cacheLock = NSLock()
    private var entriesByPage: [Int: CachedPageEntry] = [:]
    private var lruOrder: [Int] = []
    private var currentCacheBytes: Int = 0
    private var memoryWarningObserver: NSObjectProtocol?

    public init(maxCacheMemoryBytes: Int = 32 * 1024 * 1024, bundle: Bundle = .main) {
        self.maxCacheMemoryBytes = max(1, maxCacheMemoryBytes)
        self.bundle = bundle
        super.init()
        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clearCache()
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public static func getPageFileName(_ pageNumber: Int) -> String {
        let safePage = min(max(pageNumber, 1), 604)
        return String(format: "page_%03d.webp", safePage)
    }

    public static func getPageResourceName(_ pageNumber: Int) -> String {
        let safePage = min(max(pageNumber, 1), 604)
        return String(format: "page_%03d", safePage)
    }

    public func pageURL(for pageNumber: Int) -> URL? {
        let resourceName = Self.getPageResourceName(pageNumber)
        return bundle.url(forResource: resourceName, withExtension: "webp", subdirectory: Self.pagesAssetSubdir)
            ?? bundle.url(forResource: resourceName, withExtension: "webp")
    }

    public func loadPageImage(pageNumber: Int) async -> UIImage? {
        await decodeActor.loadPageImage(pageNumber: pageNumber, manager: self)
    }

    public func getPageImageSync(_ pageNumber: Int) -> UIImage? {
        let safePage = min(max(pageNumber, 1), 604)

        cacheLock.lock()
        if let cached = entriesByPage[safePage] {
            if let idx = lruOrder.firstIndex(of: safePage) {
                lruOrder.remove(at: idx)
                lruOrder.append(safePage)
            }
            cacheLock.unlock()
            return cached.image
        }
        cacheLock.unlock()

        guard let url = pageURL(for: safePage),
              let image = decodeWebP(at: url) else {
            return nil
        }

        let entryBytes = Self.computeEntryBytes(for: image)
        guard entryBytes <= maxCacheMemoryBytes else {
            return image
        }

        let entry = CachedPageEntry(page: safePage, image: image, bytes: entryBytes)
        cacheLock.lock()
        if let existing = entriesByPage.removeValue(forKey: safePage) {
            currentCacheBytes = max(0, currentCacheBytes - existing.bytes)
            lruOrder.removeAll { $0 == safePage }
        }
        while currentCacheBytes + entryBytes > maxCacheMemoryBytes, !lruOrder.isEmpty {
            let oldest = lruOrder.removeFirst()
            if let removed = entriesByPage.removeValue(forKey: oldest) {
                currentCacheBytes = max(0, currentCacheBytes - removed.bytes)
            }
        }
        entriesByPage[safePage] = entry
        lruOrder.append(safePage)
        currentCacheBytes += entryBytes
        cacheLock.unlock()

        return image
    }

    public func preloadPages(centerPage: Int, radius: Int = 1) async {
        await decodeActor.preloadPages(centerPage: centerPage, radius: radius, manager: self)
    }

    public func trimToSize(maxBytes: Int) {
        let targetMax = max(0, maxBytes)
        cacheLock.lock()
        defer { cacheLock.unlock() }
        while currentCacheBytes > targetMax, !lruOrder.isEmpty {
            let oldest = lruOrder.removeFirst()
            if let removed = entriesByPage.removeValue(forKey: oldest) {
                currentCacheBytes = max(0, currentCacheBytes - removed.bytes)
            }
        }
    }

    public func clearCache() {
        cacheLock.lock()
        entriesByPage.removeAll()
        lruOrder.removeAll()
        currentCacheBytes = 0
        cacheLock.unlock()
    }

    public func getCacheSizeBytes() -> Int {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return currentCacheBytes
    }

    public func getCachedPagesCount() -> Int {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return entriesByPage.count
    }

    private func decodeWebP(at url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    private static func computeEntryBytes(for image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return max(cgImage.bytesPerRow * cgImage.height, estimatedPageBytes)
        }
        return estimatedPageBytes
    }
}
