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
/// Backed by Foundation `NSCache` with an explicit memory budget (default 32 MB) and cooperative cancellation.
public final class QuranPageManager: NSObject, NSCacheDelegate {
    public static let pagesAssetSubdir = "quran/pages"
    public static let estimatedPageBytes = 1260 * 2038 * 2

    private let maxCacheMemoryBytes: Int
    private let bundle: Bundle
    private let nsCache = NSCache<NSNumber, CachedPageEntry>()
    private let decodeActor = PageDecodeActor()
    private let trackingLock = NSRecursiveLock()
    private var trackedEntryBytes: [Int: Int] = [:]
    private var trackedOrder: [Int] = []
    private var currentCacheBytes: Int = 0

    public init(maxCacheMemoryBytes: Int = 32 * 1024 * 1024, bundle: Bundle = .main) {
        self.maxCacheMemoryBytes = max(1, maxCacheMemoryBytes)
        self.bundle = bundle
        super.init()
        self.nsCache.totalCostLimit = self.maxCacheMemoryBytes
        self.nsCache.delegate = self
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
        let key = NSNumber(value: safePage)
        if let cached = nsCache.object(forKey: key) {
            return cached.image
        }

        guard let url = pageURL(for: safePage),
              let image = decodeWebP(at: url) else {
            return nil
        }

        let entryBytes = Self.computeEntryBytes(for: image)
        guard entryBytes <= maxCacheMemoryBytes else {
            return image
        }

        trackingLock.lock()
        while currentCacheBytes + entryBytes > maxCacheMemoryBytes, !trackedOrder.isEmpty {
            let oldest = trackedOrder.removeFirst()
            nsCache.removeObject(forKey: NSNumber(value: oldest))
            if let removed = trackedEntryBytes.removeValue(forKey: oldest) {
                currentCacheBytes = max(0, currentCacheBytes - removed)
            }
        }
        if let existing = trackedEntryBytes.removeValue(forKey: safePage) {
            currentCacheBytes = max(0, currentCacheBytes - existing)
            trackedOrder.removeAll { $0 == safePage }
        }
        let entry = CachedPageEntry(page: safePage, image: image, bytes: entryBytes)
        trackedEntryBytes[safePage] = entryBytes
        trackedOrder.append(safePage)
        currentCacheBytes += entryBytes
        nsCache.setObject(entry, forKey: key, cost: entryBytes)
        trackingLock.unlock()

        return image
    }

    public func preloadPages(centerPage: Int, radius: Int = 1) async {
        await decodeActor.preloadPages(centerPage: centerPage, radius: radius, manager: self)
    }

    public func trimToSize(maxBytes: Int) {
        let targetMax = max(0, maxBytes)
        trackingLock.lock()
        defer { trackingLock.unlock() }
        while currentCacheBytes > targetMax, !trackedOrder.isEmpty {
            let oldest = trackedOrder.removeFirst()
            nsCache.removeObject(forKey: NSNumber(value: oldest))
            if let removed = trackedEntryBytes.removeValue(forKey: oldest) {
                currentCacheBytes = max(0, currentCacheBytes - removed)
            }
        }
    }

    public func clearCache() {
        trackingLock.lock()
        nsCache.removeAllObjects()
        trackedEntryBytes.removeAll()
        trackedOrder.removeAll()
        currentCacheBytes = 0
        trackingLock.unlock()
    }

    public func getCacheSizeBytes() -> Int {
        trackingLock.lock()
        defer { trackingLock.unlock() }
        return currentCacheBytes
    }

    public func getCachedPagesCount() -> Int {
        trackingLock.lock()
        defer { trackingLock.unlock() }
        return trackedEntryBytes.count
    }

    public func cache(_ cache: NSCache<AnyObject, AnyObject>, willEvictObject obj: Any) {
        guard let evicted = obj as? CachedPageEntry else { return }
        trackingLock.lock()
        if let removed = trackedEntryBytes.removeValue(forKey: evicted.page) {
            currentCacheBytes = max(0, currentCacheBytes - removed)
            trackedOrder.removeAll { $0 == evicted.page }
        }
        trackingLock.unlock()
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
