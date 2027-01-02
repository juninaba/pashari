import CoreGraphics
import Foundation
import Testing

@testable import Pashari

struct ScrollOverviewMakerTests {
    private let width = 26
    private let frameHeight = 60
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    @Test func theFirstFrameIsTheWholeOverview() throws {
        let document = noise(height: 200)
        let capture = makeCapture()

        let overview = try #require(capture.add(document.frame(at: 0, height: frameHeight)))

        #expect(overview.pictureHeight == frameHeight)
        #expect(overview.visibleRows == 0..<frameHeight)
        #expect(overview.image.width == 9)
        #expect(overview.imageHeight == 60)
        try expectTheWholePicture(in: overview, of: capture)
    }

    @Test(arguments: [
        [0, 1, 11, 40, 75, 110, 141],
        [0, 35, 70, 50, 20, 10, 0, 35, 70, 105],
        [0, 30, 60, 55, 45, 60, 95, 130, 165, 200],
    ])
    func itMatchesThePictureAfterEveryScroll(offsets: [Int]) throws {
        let document = noise(height: 400)
        let header = noise(height: 7, seed: 2)
        let footer = noise(height: 5, seed: 3)
        for (header, footer) in [(nil, nil), (header, footer)] as [(Document?, Document?)] {
            let capture = makeCapture()
            for offset in offsets {
                let frame = document.frame(at: offset, height: frameHeight, header: header, footer: footer)
                let overview = try #require(capture.add(frame))
                #expect(overview.visibleRows == offset..<offset + frameHeight)
                try expectTheWholePicture(in: overview, of: capture)
            }
            #expect(capture.stitcher.finishedHeight == offsets.max()! + frameHeight)
        }
    }

    @Test func rowsThatTakeANewLookLaterFollowThePicture() throws {
        let document = noise(height: 400)
        let capture = makeCapture()
        for offset in [0, 40, 80] {
            _ = capture.add(document.frame(at: offset, height: frameHeight))
        }
        var loaded = document
        loaded.paint(columns: 0..<width, rows: 100..<118, value: 230)

        for offset in [80, 60, 30, 75] {
            let overview = try #require(capture.add(loaded.frame(at: offset, height: frameHeight)))
            try expectTheWholePicture(in: overview, of: capture)
        }
    }

    @Test func aFooterThatShrinksIsFilledInLikeThePicture() throws {
        let document = noise(height: 400)
        let tallFooter = noise(height: 20, seed: 4)
        let shortFooter = noise(height: 5, seed: 5)
        let capture = makeCapture()

        for (offset, footer) in [(0, nil), (50, nil), (40, tallFooter), (25, shortFooter), (60, shortFooter)]
            as [(Int, Document?)] {
            let overview = try #require(capture.add(document.frame(at: offset, height: frameHeight, footer: footer)))
            try expectTheWholePicture(in: overview, of: capture)
        }
    }

    @Test func aFooterThatGoesAwayLeavesNoTraceInTheLastLine() throws {
        let document = noise(height: 400)
        let footer = noise(height: 10, seed: 4)
        let capture = makeCapture()

        for (offset, footer) in [(0, nil), (50, nil), (30, footer), (10, nil)] as [(Int, Document?)] {
            let overview = try #require(capture.add(document.frame(at: offset, height: frameHeight, footer: footer)))
            try expectTheWholePicture(in: overview, of: capture)
        }
    }

    @Test func blankSpaceThatIsCutFromThePictureIsCutFromTheOverview() throws {
        let document = noise(height: 200, seed: 6)
        let end = 200 - frameHeight
        let capture = makeCapture()
        var heights: [Int] = []

        for offset in [0, 50, 100, end, end + 10, end + 20, end + 12, end, 100, 60, 30, 70, 110, end] {
            let overshoot = max(0, offset - end)
            var frame = document.slice(at: offset, height: frameHeight - overshoot)
            frame.rows += Array(repeating: [UInt8](repeating: 236, count: width * 4), count: overshoot)
            let overview = try #require(capture.add(frame))
            heights.append(overview.pictureHeight)
            try expectTheWholePicture(in: overview, of: capture)
        }
        #expect(heights.max() == 220)
        #expect(heights.last == 200)
    }

    @Test func aPictureOfAnyLengthFitsIntoTheSameMemory() throws {
        let document = smoothDocument(height: 2000)
        let capture = makeCapture(maximumSize: CGSize(width: 8, height: 50))
        var lastHeight = 0

        for offset in stride(from: 0, through: 1900, by: 25) {
            let overview = try #require(capture.add(document.frame(at: offset, height: frameHeight)))
            #expect(overview.image.height <= 100)
            #expect(overview.imageHeight >= overview.pictureHeight)
            lastHeight = overview.pictureHeight
            try expectTheWholePicture(in: overview, of: capture, within: 14)
        }
        #expect(lastHeight == 1900 + frameHeight)
        #expect(capture.maker.rowsPerLine == 24)
    }

    @Test func aboveTheStartTheVisibleRowsLieOutsideThePicture() throws {
        let document = noise(height: 400)
        let capture = makeCapture()

        _ = capture.add(document.frame(at: 200, height: frameHeight))
        let overview = try #require(capture.add(document.frame(at: 170, height: frameHeight)))

        #expect(overview.visibleRows == -30..<30)
        #expect(overview.pictureHeight == frameHeight)
        try expectTheWholePicture(in: overview, of: capture)
    }

    @Test func theTrackerKeepsTheLastOverviewWhileTheContentIsLost() throws {
        let document = noise(height: 400)
        var stitcher = ScrollStitcher(width: width, height: frameHeight, maximumHeight: 130)
        var tracker = ScrollRecorder.ProgressTracker(
            previewTailRows: 0,
            overviewMaker: ScrollOverviewMaker(pictureWidth: width, maximumSize: CGSize(width: 8, height: 400))
        )
        func step(_ offset: Int) -> ScrollRecorder.Progress? {
            let outcome = document.frame(at: offset, height: frameHeight).withFrame { stitcher.add($0) }
            return tracker.update(after: outcome, stitcher: stitcher, colorSpace: colorSpace)
        }

        _ = step(0)
        let scrolled = try #require(step(40)?.overview)
        let lost = try #require(step(300))
        #expect(lost.isLost)
        #expect(lost.overview == scrolled)
        #expect(lost.preview == nil)

        let found = try #require(step(60))
        #expect(!found.isLost)
        #expect(found.overview?.visibleRows == 60..<120)
        let full = try #require(step(90))
        #expect(full.isFull)
        #expect(full.overview?.pictureHeight == 130)
        #expect(step(100) == nil)
    }

    private final class Capture {
        private(set) var stitcher: ScrollStitcher
        private(set) var maker: ScrollOverviewMaker
        private let colorSpace: CGColorSpace

        init(stitcher: ScrollStitcher, maker: ScrollOverviewMaker, colorSpace: CGColorSpace) {
            self.stitcher = stitcher
            self.maker = maker
            self.colorSpace = colorSpace
        }

        func add(_ slice: Document.Slice) -> ScrollOverview? {
            _ = slice.withNoise().withFrame { stitcher.add($0) }
            return maker.update(from: stitcher, colorSpace: colorSpace)
        }
    }

    private func makeCapture(maximumSize: CGSize = CGSize(width: 8, height: 400)) -> Capture {
        Capture(
            stitcher: ScrollStitcher(width: width, height: frameHeight, maximumHeight: 10_000),
            maker: ScrollOverviewMaker(pictureWidth: width, maximumSize: maximumSize),
            colorSpace: colorSpace
        )
    }

    private func noise(height: Int, seed: UInt64 = 1) -> Document {
        Document.noise(width: width, height: height, seed: seed)
    }

    private func smoothDocument(height: Int, seed: UInt64 = 1) -> Document {
        let noise = Document.noise(width: width, height: height, seed: seed)
        return Document(rows: noise.rows.enumerated().map { y, row in
            let base = 110 + 70 * sin(Double(y) / 9 + Double(seed))
            return row.enumerated().map { index, value in
                index % 4 == 3 ? 255 : UInt8(base + Double(index % 4) * 8 + Double(value) / 16)
            }
        })
    }

    private func expectTheWholePicture(
        in overview: ScrollOverview,
        of capture: Capture,
        within tolerance: Double = 1,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let picture = try #require(capture.stitcher.makeImage(colorSpace: colorSpace))
        #expect(overview.pictureHeight == picture.height, sourceLocation: sourceLocation)
        let source = picture.dataProvider!.data! as Data
        let drawn = overview.image.dataProvider!.data! as Data
        let rows = capture.maker.rowsPerLine
        let columns = capture.maker.columnsPerDot
        #expect(overview.image.height == (picture.height + rows - 1) / rows, sourceLocation: sourceLocation)
        var largest = 0.0
        for line in 0..<overview.image.height {
            let sourceRows = line * rows..<min((line + 1) * rows, picture.height)
            for dot in 0..<overview.image.width {
                let sourceColumns = dot * columns..<min((dot + 1) * columns, width)
                for channel in 0..<4 {
                    var sum = 0.0
                    for y in sourceRows {
                        for x in sourceColumns {
                            sum += Double(source[(y * width + x) * 4 + channel])
                        }
                    }
                    let mean = sum / Double(sourceRows.count * sourceColumns.count)
                    largest = max(largest, abs(mean - Double(drawn[(line * overview.image.width + dot) * 4 + channel])))
                }
            }
        }
        #expect(largest <= tolerance, "Off by \(largest)", sourceLocation: sourceLocation)
    }
}
