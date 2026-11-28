import SwiftUI
import UIKit

private final class MushafLayoutCache {
    private var cachedKey: LayoutKey?
    private var cachedProjection: CoordinateNormalizer.ViewportProjection?
    private var cachedTapLines: [NormalizedLineRect] = []
    private var cachedHighlightByLine: [Int: NormalizedLineRect] = [:]

    private struct LayoutKey: Equatable {
        let pageNumber: Int
        let lines: [LineRect]
        let width: Float
        let height: Float
    }

    struct Snapshot {
        let projection: CoordinateNormalizer.ViewportProjection
        let tapLines: [NormalizedLineRect]
        let highlightByLine: [Int: NormalizedLineRect]
    }

    func resolve(
        pageNumber: Int,
        lines: [LineRect],
        viewportWidth: Float,
        viewportHeight: Float,
        normalizer: CoordinateNormalizer
    ) -> Snapshot {
        let key = LayoutKey(pageNumber: pageNumber, lines: lines, width: viewportWidth, height: viewportHeight)
        if key == cachedKey, let proj = cachedProjection {
            return Snapshot(projection: proj, tapLines: cachedTapLines, highlightByLine: cachedHighlightByLine)
        }

        let proj = normalizer.calculateProjection(viewportWidth: viewportWidth, viewportHeight: viewportHeight)
        let tapLines = normalizer.normalizeAll(
            lines: lines,
            viewportWidth: viewportWidth,
            viewportHeight: viewportHeight,
            verticalAbsorptionPx: 8.0,
            density: 1.0
        )
        var highlightMap: [Int: NormalizedLineRect] = [:]
        highlightMap.reserveCapacity(lines.count)
        for line in lines where line.isReadable {
            highlightMap[line.lineNumber] = normalizer.normalize(
                line: line,
                viewportWidth: viewportWidth,
                viewportHeight: viewportHeight,
                verticalAbsorptionPx: 4.0,
                density: 1.0
            )
        }

        cachedKey = key
        cachedProjection = proj
        cachedTapLines = tapLines
        cachedHighlightByLine = highlightMap
        return Snapshot(projection: proj, tapLines: tapLines, highlightByLine: highlightMap)
    }
}

/// Authentic Madinah Mushaf page view displaying the WebP texture and highlighting the active line.
public struct QuranPageView: View {
    public let pageNumber: Int
    public let pageImage: UIImage?
    public let lines: [LineRect]
    public let activeLine: Int?
    public let highlightColor: Color
    public let onLineClicked: ((Int) -> Void)?

    private let normalizer = CoordinateNormalizer()
    @State private var layoutCache = MushafLayoutCache()

    public init(
        pageNumber: Int,
        pageImage: UIImage?,
        lines: [LineRect],
        activeLine: Int? = nil,
        highlightColor: Color = QuranColors.mushafHighlight,
        onLineClicked: ((Int) -> Void)? = nil
    ) {
        self.pageNumber = pageNumber
        self.pageImage = pageImage
        self.lines = lines
        self.activeLine = activeLine
        self.highlightColor = highlightColor
        self.onLineClicked = onLineClicked
    }

    public var body: some View {
        GeometryReader { geo in
            let canvasW = Float(geo.size.width)
            let canvasH = Float(geo.size.height)
            let layout = layoutCache.resolve(
                pageNumber: pageNumber,
                lines: lines,
                viewportWidth: canvasW,
                viewportHeight: canvasH,
                normalizer: normalizer
            )
            let proj = layout.projection
            let normHighlight = activeLine.flatMap { layout.highlightByLine[$0] }

            ZStack(alignment: .topLeading) {
                QuranColors.mushafPaper

                if let image = pageImage {
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(
                            width: CGFloat(proj.renderedWidth),
                            height: CGFloat(proj.renderedHeight)
                        )
                        .offset(
                            x: CGFloat(proj.offsetX),
                            y: CGFloat(proj.offsetY)
                        )

                    if let highlight = normHighlight {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(highlightColor)
                            .frame(
                                width: max(0, CGFloat(highlight.width)),
                                height: max(0, CGFloat(highlight.height))
                            )
                            .offset(
                                x: CGFloat(highlight.left),
                                y: CGFloat(highlight.top)
                            )
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        guard let onLineClicked else { return }
                        let tapX = Float(value.location.x)
                        let tapY = Float(value.location.y)
                        guard let clickedLine = normalizer.findLineAt(
                            x: tapX,
                            y: tapY,
                            lines: layout.tapLines,
                            density: 1.0
                        ) else {
                            return
                        }
                        if let selected = lines.first(where: { $0.lineNumber == clickedLine }), selected.isReadable {
                            onLineClicked(clickedLine)
                        } else if let nearestReadable = lines
                            .filter(\.isReadable)
                            .min(by: { abs($0.lineNumber - clickedLine) < abs($1.lineNumber - clickedLine) }) {
                            onLineClicked(nearestReadable.lineNumber)
                        }
                    }
            )
            // Lock coordinate space to LTR so top-left origin matches 1260x2038 Mushaf coordinates
            .environment(\.layoutDirection, .leftToRight)
        }
        .background(QuranColors.mushafPaper)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("صفحة المصحف الشريف رقم \(pageNumber)")
        .accessibilityIdentifier("mushaf_page_canvas")
    }
}
