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

private actor LineBoundsQueryActor {
    private let database: AyahInfoDatabase

    init(database: AyahInfoDatabase) {
        self.database = database
    }

    func getLinesForPage(_ pageNumber: Int) -> [LineRect] {
        guard !Task.isCancelled else { return [] }
        return database.getLinesForPage(pageNumber)
    }

    func getAyahRangeInfo(surahNumber: Int, startAyah: Int, endAyah: Int) -> AyahPageRange? {
        guard !Task.isCancelled else { return nil }
        return database.getAyahRangeInfo(surahNumber: surahNumber, startAyah: startAyah, endAyah: endAyah)
    }

    func getAyahLineRangeOnPage(
        surahNumber: Int,
        startAyah: Int,
        endAyah: Int,
        pageNumber: Int
    ) -> ClosedRange<Int>? {
        guard !Task.isCancelled else { return nil }
        return database.getAyahLineRangeOnPage(
            surahNumber: surahNumber,
            startAyah: startAyah,
            endAyah: endAyah,
            pageNumber: pageNumber
        )
    }
}

public final class AyahInfoLineBoundsRepositoryImpl: LineBoundsRepository {
    private let database: AyahInfoDatabase
    private let queryActor: LineBoundsQueryActor

    public init(database: AyahInfoDatabase = .shared) {
        self.database = database
        self.queryActor = LineBoundsQueryActor(database: database)
    }

    public func getLinesForPage(_ pageNumber: Int) async -> [LineRect] {
        await queryActor.getLinesForPage(pageNumber)
    }

    public func getLinesForPageSync(_ pageNumber: Int) -> [LineRect] {
        database.getLinesForPage(pageNumber)
    }

    public func getPageLineCount(_ pageNumber: Int) -> Int {
        database.getPageLineCount(pageNumber: pageNumber)
    }

    public func getAyahRangeInfo(surahNumber: Int, startAyah: Int, endAyah: Int) async -> AyahPageRange? {
        await queryActor.getAyahRangeInfo(surahNumber: surahNumber, startAyah: startAyah, endAyah: endAyah)
    }

    public func getAyahLineRangeOnPage(
        surahNumber: Int,
        startAyah: Int,
        endAyah: Int,
        pageNumber: Int
    ) async -> ClosedRange<Int>? {
        await queryActor.getAyahLineRangeOnPage(
            surahNumber: surahNumber,
            startAyah: startAyah,
            endAyah: endAyah,
            pageNumber: pageNumber
        )
    }
}
