import Foundation

public protocol LineBoundsRepository {
    func getLinesForPage(_ pageNumber: Int) async -> [LineRect]
    func getLinesForPageSync(_ pageNumber: Int) -> [LineRect]
    func getPageLineCount(_ pageNumber: Int) -> Int
    func getAyahRangeInfo(surahNumber: Int, startAyah: Int, endAyah: Int) async -> AyahPageRange?
    func getAyahLineRangeOnPage(
        surahNumber: Int,
        startAyah: Int,
        endAyah: Int,
        pageNumber: Int
    ) async -> ClosedRange<Int>?
}

/// Asynchronous facade over the read-only thread-safe `AyahInfoDatabase` with cooperative task cancellation.
public final class AyahInfoLineBoundsRepositoryImpl: LineBoundsRepository {
    private let database: AyahInfoDatabase

    public init(database: AyahInfoDatabase = .shared) {
        self.database = database
    }

    public func getLinesForPage(_ pageNumber: Int) async -> [LineRect] {
        guard !Task.isCancelled else { return [] }
        let db = database
        return await Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return [] }
            return db.getLinesForPage(pageNumber)
        }.value
    }

    public func getLinesForPageSync(_ pageNumber: Int) -> [LineRect] {
        database.getLinesForPage(pageNumber)
    }

    public func getPageLineCount(_ pageNumber: Int) -> Int {
        database.getPageLineCount(pageNumber: pageNumber)
    }

    public func getAyahRangeInfo(surahNumber: Int, startAyah: Int, endAyah: Int) async -> AyahPageRange? {
        guard !Task.isCancelled else { return nil }
        let db = database
        return await Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return nil }
            return db.getAyahRangeInfo(surahNumber: surahNumber, startAyah: startAyah, endAyah: endAyah)
        }.value
    }

    public func getAyahLineRangeOnPage(
        surahNumber: Int,
        startAyah: Int,
        endAyah: Int,
        pageNumber: Int
    ) async -> ClosedRange<Int>? {
        guard !Task.isCancelled else { return nil }
        let db = database
        return await Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return nil }
            return db.getAyahLineRangeOnPage(
                surahNumber: surahNumber,
                startAyah: startAyah,
                endAyah: endAyah,
                pageNumber: pageNumber
            )
        }.value
    }
}
