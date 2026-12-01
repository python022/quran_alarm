import XCTest
@testable import QuranAlarm

final class QuranPageManagerTests: XCTestCase {

    func testAll604WebPPagesExistInBundle() {
        let manager = QuranPageManager(bundle: .main)
        for page in 1...604 {
            XCTAssertNotNil(manager.pageURL(for: page), "Missing bundled WebP for page \(page)")
        }
    }

    func testDecodesPagesAndEnforcesTrueLRUMemoryBudget() {
        let budget = 32 * 1024 * 1024
        let manager = QuranPageManager(maxCacheMemoryBytes: budget, bundle: .main)

        let firstImage = manager.getPageImageSync(1)
        XCTAssertNotNil(firstImage)
        XCTAssertEqual(firstImage?.cgImage?.width, 1260)
        XCTAssertEqual(firstImage?.cgImage?.height, 2038)

        let singlePageBytes = manager.getCacheSizeBytes()
        XCTAssertGreaterThan(singlePageBytes, 0)

        // Verify True LRU (not FIFO): with a 2-page budget, touching page 1 after page 2 must evict page 2 when page 3 loads!
        let twoPageManager = QuranPageManager(maxCacheMemoryBytes: singlePageBytes * 2 + 1024, bundle: .main)
        _ = twoPageManager.getPageImageSync(1)
        _ = twoPageManager.getPageImageSync(2)
        _ = twoPageManager.getPageImageSync(1) // Refresh page 1 as most recently used
        _ = twoPageManager.getPageImageSync(3) // Must evict page 2 (least recently used), keeping page 1!

        XCTAssertTrue(twoPageManager.isPageCached(1), "Recently accessed page 1 must remain cached under True LRU")
        XCTAssertFalse(twoPageManager.isPageCached(2), "Least recently used page 2 must be evicted")
        XCTAssertTrue(twoPageManager.isPageCached(3))

        for page in 1...20 {
            let img = manager.getPageImageSync(page)
            XCTAssertNotNil(img, "Failed to decode WebP page \(page)")
            XCTAssertLessThanOrEqual(manager.getCacheSizeBytes(), budget)
        }

        XCTAssertGreaterThan(manager.getCachedPagesCount(), 0)
        manager.trimToSize(maxBytes: 1)
        XCTAssertEqual(manager.getCachedPagesCount(), 0)
        XCTAssertEqual(manager.getCacheSizeBytes(), 0)
    }
}
