import Accelerate
import CoreGraphics
import Foundation

nonisolated struct ScrollOverview: Equatable, Sendable {
    let image: CGImage
    let imageHeight: Int
    let pictureHeight: Int
    let visibleRows: Range<Int>

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.image === rhs.image && lhs.visibleRows == rhs.visibleRows && lhs.pictureHeight == rhs.pictureHeight
    }
}

nonisolated struct ScrollOverviewMaker {
    private static let sampledRows = 4

    let columnsPerDot: Int
    private(set) var rowsPerLine: Int
    private(set) var lineCount = 0

    private let width: Int
    private let sourceRowLength: Int
    private let maximumLineCount: Int
    private let columnFilter: [Float]
    private var dots: [UInt8] = []
    private var lastVisibleRows = 0..<0
    private var lastContentHeight = 0

    init(pictureWidth: Int, maximumSize: CGSize) {
        precondition(pictureWidth > 0 && maximumSize.width >= 1 && maximumSize.height >= 1)
        columnsPerDot = max(1, pictureWidth / Int(maximumSize.width))
        rowsPerLine = columnsPerDot
        width = (pictureWidth + columnsPerDot - 1) / columnsPerDot
        sourceRowLength = pictureWidth * 4
        maximumLineCount = Int(maximumSize.height) * 2
        columnFilter = (0...(columnsPerDot - 1) * 4).map { $0 % 4 == 0 ? 1 : 0 }
    }

    mutating func update(from stitcher: ScrollStitcher, colorSpace: CGColorSpace) -> ScrollOverview? {
        let pictureHeight = stitcher.finishedHeight
        guard pictureHeight > 0 else { return nil }
        while lines(for: pictureHeight) > maximumLineCount {
            halveLines()
        }
        resize(to: lines(for: pictureHeight))

        let visibleRows = stitcher.visibleRows
        let contentHeight = stitcher.stitchedContentHeight
        let seen = min(visibleRows.lowerBound, lastVisibleRows.lowerBound)
            ..< max(visibleRows.upperBound, lastVisibleRows.upperBound)
        let lastKeptRow = max(0, min(contentHeight, lastContentHeight) - 1)
        let end = lastKeptRow..<pictureHeight
        for changed in Self.joined(lineRange(of: seen), lineRange(of: end)) {
            drawLines(changed, of: stitcher)
        }
        lastVisibleRows = visibleRows
        lastContentHeight = contentHeight

        guard let image = makeImage(colorSpace: colorSpace) else { return nil }
        return ScrollOverview(
            image: image,
            imageHeight: lineCount * rowsPerLine,
            pictureHeight: pictureHeight,
            visibleRows: visibleRows
        )
    }

    private var lineLength: Int { width * 4 }

    private func lines(for rows: Int) -> Int {
        (rows + rowsPerLine - 1) / rowsPerLine
    }

    private func lineRange(of rows: Range<Int>) -> Range<Int> {
        let rows = rows.clamped(to: 0..<lineCount * rowsPerLine)
        return rows.isEmpty ? 0..<0 : rows.lowerBound / rowsPerLine..<lines(for: rows.upperBound)
    }

    private static func joined(_ a: Range<Int>, _ b: Range<Int>) -> [Range<Int>] {
        guard a.overlaps(b) else { return [a, b] }
        return [min(a.lowerBound, b.lowerBound)..<max(a.upperBound, b.upperBound)]
    }

    private mutating func resize(to count: Int) {
        let length = count * lineLength
        if dots.count > length {
            dots.removeLast(dots.count - length)
        } else {
            dots += [UInt8](repeating: 0, count: length - dots.count)
        }
        lineCount = count
    }

    private mutating func halveLines() {
        let (count, length) = (lineCount, lineLength)
        let samples = vDSP_Length(length)
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: length * 2)
        defer { scratch.deallocate() }
        let (upper, lower) = (scratch, scratch + length)
        var half: Float = 0.5
        dots.withUnsafeMutableBufferPointer { dots in
            guard let dots = dots.baseAddress else { return }
            for line in 0..<(count + 1) / 2 {
                vDSP_vfltu8(dots + 2 * line * length, 1, upper, 1, samples)
                vDSP_vfltu8(dots + min(2 * line + 1, count - 1) * length, 1, lower, 1, samples)
                vDSP_vasm(upper, 1, lower, 1, &half, upper, 1, samples)
                vDSP_vfixru8(upper, 1, dots + line * length, 1, samples)
            }
        }
        rowsPerLine *= 2
        resize(to: (count + 1) / 2)
    }

    private mutating func drawLines(_ lines: Range<Int>, of stitcher: ScrollStitcher) {
        guard !lines.isEmpty else { return }
        let (rowsPerLine, lineLength, columnsPerDot) = (rowsPerLine, lineLength, columnsPerDot)
        let firstRow = lines.lowerBound * rowsPerLine
        let rows = firstRow..<min(lines.upperBound * rowsPerLine, stitcher.finishedHeight)
        let source = stitcher.finishedRows(rows)
        let paddedLength = width * columnsPerDot * 4
        let lastDotWeight = Float(columnsPerDot * 4) / Float(sourceRowLength - (width - 1) * columnsPerDot * 4)
        let (used, dotCount) = (vDSP_Length(sourceRowLength), vDSP_Length(width))
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: paddedLength * 2 + width)
        defer { scratch.deallocate() }
        let (row, sum, channel) = (scratch, scratch + paddedLength, scratch + paddedLength * 2)

        source.withUnsafeBytes { source in
            let source = source.bindMemory(to: UInt8.self).baseAddress!
            dots.withUnsafeMutableBufferPointer { dots in
                for line in lines {
                    let start = line * rowsPerLine - firstRow
                    let available = min(rowsPerLine, rows.count - start)
                    let samples = min(Self.sampledRows, available)
                    vDSP_vclr(sum, 1, vDSP_Length(paddedLength))
                    for sample in 0..<samples {
                        let y = start + (2 * sample + 1) * available / (2 * samples)
                        vDSP_vfltu8(source + y * sourceRowLength, 1, row, 1, used)
                        vDSP_vadd(sum, 1, row, 1, sum, 1, used)
                    }
                    var weight = 1 / Float(samples * columnsPerDot)
                    let output = dots.baseAddress! + line * lineLength
                    for index in 0..<4 {
                        vDSP_desamp(
                            sum + index, vDSP_Stride(columnsPerDot * 4), columnFilter,
                            channel, dotCount, vDSP_Length(columnFilter.count)
                        )
                        channel[width - 1] *= lastDotWeight
                        vDSP_vsmul(channel, 1, &weight, channel, 1, dotCount)
                        vDSP_vfixru8(channel, 1, output + index, 4, dotCount)
                    }
                }
            }
        }
    }

    private func makeImage(colorSpace: CGColorSpace) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(dots) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: lineCount,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: lineLength,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}
