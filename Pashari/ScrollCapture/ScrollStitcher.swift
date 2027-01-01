import Accelerate
import CoreGraphics
import Foundation

nonisolated struct ScrollStitcher {
    struct Frame {
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let pixels: UnsafeRawPointer

        func row(_ y: Int) -> UnsafeRawPointer {
            pixels + y * bytesPerRow
        }
    }

    enum Outcome: Equatable {
        case started
        case unchanged
        case scrolled(Int)
        case changedInPlace
        case lost
        case ignored
        case full
    }

    let width: Int
    let height: Int
    let maximumHeight: Int

    private var canvas = Data()
    private var canvasDistances: [Int] = []
    private var frameTop = 0
    private var lastMiddle = 0
    private var canvasHeader: Int?
    private var header: Int?
    private var footer: Int?
    private var lastFrame = Data()
    private var lastSignatures: Signatures?
    private var lastChangedRows = 0..<0
    private var lastBackfilledRows = 0..<0
    private var isFull = false

    private let rowLength: Int
    private let summarizer: Summarizer

    static let tolerance: Float = 1.5
    private static let maximumRepeats = 3
    private static let minimumSupport = 8
    private static let minimumAgreement = 0.4

    init(width: Int, height: Int, maximumHeight: Int, ignoringRightColumns: Int = 0) {
        precondition(width > 0 && height > 0, "A frame needs at least one pixel")
        self.width = width
        self.height = height
        self.maximumHeight = max(maximumHeight, height)
        rowLength = width * 4
        let ignored = min(max(ignoringRightColumns, 0), width - 1)
        summarizer = Summarizer(comparedWidth: width - ignored)
    }

    var pictureHeight: Int {
        canvasHeight + (footer ?? 0)
    }

    private(set) var stitchedContentHeight = 0

    var finishedHeight: Int {
        stitchedContentHeight + (footer ?? 0)
    }

    var visibleRows: Range<Int> {
        frameTop..<(frameTop + height)
    }

    func lastFrameOverlapsTail(maximumRows: Int) -> Bool {
        let frameStart = max(frameTop + (header ?? 0), canvasHeader ?? 0)
        let frameEnd = frameTop + height - (footer ?? 0)
        return overlapsTail(frameStart..<max(frameStart, frameEnd), maximumRows: maximumRows)
    }

    func lastChangeOverlapsTail(maximumRows: Int) -> Bool {
        overlapsTail(lastChangedRows, maximumRows: maximumRows)
    }

    func lastBackfillOverlapsTail(maximumRows: Int) -> Bool {
        overlapsTail(lastBackfilledRows, maximumRows: maximumRows)
    }

    private func overlapsTail(_ rows: Range<Int>, maximumRows: Int) -> Bool {
        guard maximumRows > 0, stitchedContentHeight > 0, !rows.isEmpty else { return false }
        let tailStart = max(0, stitchedContentHeight - maximumRows)
        return max(rows.lowerBound, tailStart) < min(rows.upperBound, stitchedContentHeight)
    }

    private var canvasHeight: Int {
        canvas.count / rowLength
    }

    mutating func add(_ frame: Frame) -> Outcome {
        precondition(frame.width == width && frame.height == height, "Every frame must be the same size")
        guard !isFull else { return .full }
        let signatures = summarizer.signatures(of: frame)

        guard let last = lastSignatures else {
            keep(frame, signatures)
            canvas = lastFrame
            lastMiddle = height / 2
            canvasDistances = (0..<height).map { abs($0 - lastMiddle) }
            stitchedContentHeight = height
            return .started
        }

        let changes = signatures.distances(0..<height, to: last, from: 0)
        var top = 0
        while top < height, changes[top] <= Self.tolerance {
            top += 1
        }
        guard top < height else {
            keepLatestLook(frame, signatures)
            return .unchanged
        }
        var bottom = height
        while changes[bottom - 1] <= Self.tolerance {
            bottom -= 1
        }

        guard
            let shift = Self.shift(from: last, to: signatures, within: top..<bottom)
                ?? inPlaceChange(of: signatures, unchangedAbove: top, below: bottom)
        else {
            let thirds = canvasHeader == nil ? 2 : 1
            return (bottom - top) * 3 >= height * thirds ? .lost : .ignored
        }

        guard shift != 0 else {
            keepLatestLook(frame, signatures)
            let changedStart = max(frameTop + max(top, header ?? 0), canvasHeader ?? 0)
            let changedEnd = frameTop + min(bottom, height - (footer ?? 0))
            lastChangedRows = changedStart < changedEnd ? changedStart..<changedEnd : 0..<0
            return .changedInPlace
        }

        let fixed = Self.fixedRows(from: last, to: signatures, shift: shift)
            ?? (header: top, footer: height - bottom)
        lastBackfilledRows = 0..<0
        if canvasHeader == nil {
            canvasHeader = fixed.header
            canvas.removeSubrange((height - fixed.footer) * rowLength..<canvas.count)
            canvasDistances.removeSubrange((height - fixed.footer)...)
        } else if let footer, fixed.footer < footer {
            let last = lastFrame
            let middle = lastMiddle
            last.withUnsafeBytes { bytes in
                let frame = Frame(width: width, height: height, bytesPerRow: rowLength, pixels: bytes.baseAddress!)
                write(rows: (height - footer)..<(height - fixed.footer), of: frame, middle: middle)
            }
            let backfillStart = max(frameTop + height - footer, canvasHeader ?? 0)
            let backfillEnd = frameTop + height - fixed.footer
            if backfillStart < backfillEnd {
                lastBackfilledRows = backfillStart..<backfillEnd
            }
        }
        header = fixed.header
        footer = fixed.footer
        frameTop += shift
        lastMiddle = (fixed.header + height - fixed.footer) / 2
        write(rows: fixed.header..<(height - fixed.footer), of: frame, middle: lastMiddle)
        keep(frame, signatures)
        stitchedContentHeight = pictureContentHeight

        return isFull ? .full : .scrolled(shift)
    }

    private mutating func write(rows: Range<Int>, of frame: Frame, middle: Int) {
        let rowLength = rowLength
        let canvasHeader = canvasHeader ?? 0
        let maximumCanvasHeight = maximumHeight - (footer ?? 0)
        for y in rows {
            let row = frameTop + y
            guard row >= canvasHeader else { continue }
            let distance = abs(y - middle)
            if row < canvasHeight {
                guard distance <= canvasDistances[row] else { continue }
                canvasDistances[row] = distance
                canvas.withUnsafeMutableBytes { canvas in
                    canvas.baseAddress!
                        .advanced(by: row * rowLength)
                        .copyMemory(from: frame.row(y), byteCount: rowLength)
                }
            } else {
                guard row == canvasHeight else { return }
                guard canvasHeight < maximumCanvasHeight else {
                    isFull = true
                    return
                }
                canvas.append(frame.row(y).assumingMemoryBound(to: UInt8.self), count: rowLength)
                canvasDistances.append(distance)
            }
        }
    }

    private mutating func keepLatestLook(_ frame: Frame, _ signatures: Signatures) {
        keep(frame, signatures)
        if canvasHeader == nil {
            canvas = lastFrame
        }
    }

    private mutating func keep(_ frame: Frame, _ signatures: Signatures) {
        let (height, rowLength) = (height, rowLength)
        if lastFrame.isEmpty {
            lastFrame = Data(count: height * rowLength)
        }
        lastFrame.withUnsafeMutableBytes { copy in
            for y in 0..<height {
                copy.baseAddress!
                    .advanced(by: y * rowLength)
                    .copyMemory(from: frame.row(y), byteCount: rowLength)
            }
        }
        lastSignatures = signatures
    }

    struct Summarizer {
        let blockCount: Int
        let blockWidth: Int
        private let blockMatrix: [Float]

        init(comparedWidth: Int) {
            blockCount = min(32, comparedWidth)
            blockWidth = comparedWidth / blockCount
            let usedWidth = blockCount * blockWidth
            var matrix = [Float](repeating: 0, count: usedWidth * blockCount)
            for x in 0..<usedWidth {
                matrix[x * blockCount + x / blockWidth] = 1 / Float(blockWidth)
            }
            blockMatrix = matrix
        }

        func signatures(of frame: Frame) -> Signatures {
            let usedWidth = blockCount * blockWidth
            let rows = frame.height
            var gray = [UInt8](repeating: 0, count: usedWidth * rows)
            gray.withUnsafeMutableBytes { gray in
                var source = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: frame.pixels),
                    height: vImagePixelCount(rows),
                    width: vImagePixelCount(usedWidth),
                    rowBytes: frame.bytesPerRow
                )
                var destination = vImage_Buffer(
                    data: gray.baseAddress,
                    height: vImagePixelCount(rows),
                    width: vImagePixelCount(usedWidth),
                    rowBytes: usedWidth
                )
                let weights: [Int16] = [1, 1, 1, 0]
                vImageMatrixMultiply_ARGB8888ToPlanar8(
                    &source, &destination, weights, 3, nil, 1, vImage_Flags(kvImageNoFlags)
                )
            }
            var brightness = [Float](repeating: 0, count: gray.count)
            vDSP_vfltu8(gray, 1, &brightness, 1, vDSP_Length(gray.count))
            var values = [Float](repeating: 0, count: rows * blockCount)
            vDSP_mmul(
                brightness, 1, blockMatrix, 1, &values, 1,
                vDSP_Length(rows), vDSP_Length(blockCount), vDSP_Length(usedWidth)
            )
            return Signatures(rows: rows, length: blockCount, values: values)
        }
    }

    struct Signatures {
        let rows: Int
        let length: Int
        let values: [Float]
        let isDistinct: [Bool]
        let squaredLengths: [Float]

        init(rows: Int, length: Int, values: [Float]) {
            self.rows = rows
            self.length = length
            self.values = values

            var isDistinct = [Bool](repeating: false, count: rows)
            let structure = 2 * ScrollStitcher.tolerance
            for step in 1...2 where rows > step {
                let differences = Self.distances(values, 0, values, step, count: rows - step, length: length)
                for (row, difference) in differences.enumerated() where difference > structure {
                    isDistinct[row] = true
                    isDistinct[row + step] = true
                }
            }
            self.isDistinct = isDistinct

            var squares = [Float](repeating: 0, count: values.count)
            vDSP_vsq(values, 1, &squares, 1, vDSP_Length(values.count))
            squaredLengths = Self.rowSums(squares, rows: rows, length: length)
        }

        func matches(_ row: Int, _ other: Signatures, _ otherRow: Int) -> Bool {
            Self.distances(values, row, other.values, otherRow, count: 1, length: length)[0]
                <= ScrollStitcher.tolerance
        }

        func distances(_ rows: Range<Int>, to other: Signatures, from otherStart: Int) -> [Float] {
            Self.distances(values, rows.lowerBound, other.values, otherStart, count: rows.count, length: length)
        }

        static func distances(
            _ a: [Float],
            _ startA: Int,
            _ b: [Float],
            _ startB: Int,
            count: Int,
            length: Int
        ) -> [Float] {
            guard count > 0 else { return [] }
            var differences = [Float](repeating: 0, count: count * length)
            a.withUnsafeBufferPointer { a in
                b.withUnsafeBufferPointer { b in
                    differences.withUnsafeMutableBufferPointer { differences in
                        let all = vDSP_Length(count * length)
                        vDSP_vsub(
                            b.baseAddress! + startB * length, 1,
                            a.baseAddress! + startA * length, 1,
                            differences.baseAddress!, 1, all
                        )
                        vDSP_vabs(differences.baseAddress!, 1, differences.baseAddress!, 1, all)
                    }
                }
            }
            return rowMaxima(differences, rows: count, length: length)
        }

        private static func rowMaxima(_ values: [Float], rows: Int, length: Int) -> [Float] {
            var maxima = [Float](repeating: 0, count: rows)
            values.withUnsafeBufferPointer { values in
                maxima.withUnsafeMutableBufferPointer { maxima in
                    for column in 0..<length {
                        vDSP_vmax(
                            maxima.baseAddress!, 1, values.baseAddress! + column, vDSP_Stride(length),
                            maxima.baseAddress!, 1, vDSP_Length(rows)
                        )
                    }
                }
            }
            return maxima
        }

        private static func rowSums(_ values: [Float], rows: Int, length: Int) -> [Float] {
            var sums = [Float](repeating: 0, count: rows)
            values.withUnsafeBufferPointer { values in
                sums.withUnsafeMutableBufferPointer { sums in
                    for column in 0..<length {
                        vDSP_vadd(
                            sums.baseAddress!, 1, values.baseAddress! + column, vDSP_Stride(length),
                            sums.baseAddress!, 1, vDSP_Length(rows)
                        )
                    }
                }
            }
            return sums
        }
    }

    static func shift(from old: Signatures, to new: Signatures, within band: Range<Int>) -> Int? {
        let span = band.count
        let length = new.length
        guard span > 0 else { return nil }
        let voters = evenlySpread(band.filter { new.isDistinct[$0] }, count: 96)
        guard voters.count >= minimumSupport else { return nil }

        var oldRows = [Float](repeating: 0, count: length * span)
        old.values.withUnsafeBufferPointer { values in
            vDSP_mtrans(
                values.baseAddress! + band.lowerBound * length, 1, &oldRows, 1,
                vDSP_Length(length), vDSP_Length(span)
            )
        }
        var voterRows = [Float]()
        voterRows.reserveCapacity(voters.count * length)
        for row in voters {
            voterRows += new.values[(row * length)..<((row + 1) * length)]
        }
        var dotProducts = [Float](repeating: 0, count: voters.count * span)
        vDSP_mmul(
            voterRows, 1, oldRows, 1, &dotProducts, 1,
            vDSP_Length(voters.count), vDSP_Length(span), vDSP_Length(length)
        )
        let oldLengths = Array(old.squaredLengths[band])
        let closeEnough = Float(length) * tolerance * tolerance

        var votes = [Int](repeating: 0, count: 2 * span - 1)
        var squaredDistances = [Float](repeating: 0, count: span)
        for (index, row) in voters.enumerated() {
            var minusTwo: Float = -2
            var newLength = new.squaredLengths[row]
            dotProducts.withUnsafeBufferPointer { dotProducts in
                squaredDistances.withUnsafeMutableBufferPointer { distances in
                    vDSP_vsmsa(
                        dotProducts.baseAddress! + index * span, 1, &minusTwo, &newLength,
                        distances.baseAddress!, 1, vDSP_Length(span)
                    )
                    vDSP_vadd(distances.baseAddress!, 1, oldLengths, 1, distances.baseAddress!, 1, vDSP_Length(span))
                }
            }
            var matches: [Int] = []
            for _ in 0..<(2 * maximumRepeats + 2) {
                var smallest: Float = 0
                var position: vDSP_Length = 0
                vDSP_minvi(squaredDistances, 1, &smallest, &position, vDSP_Length(span))
                guard smallest <= closeEnough else { break }
                squaredDistances[Int(position)] = .infinity
                let oldRow = band.lowerBound + Int(position)
                if new.matches(row, old, oldRow) {
                    matches.append(oldRow)
                    if matches.count > maximumRepeats { break }
                }
            }
            guard matches.count <= maximumRepeats else { continue }
            for oldRow in matches {
                votes[oldRow - row + span - 1] += 1
            }
        }

        var best = 0
        var bestVotes = votes[span - 1]
        for distance in 1..<span {
            if votes[span - 1 + distance] > bestVotes {
                best = distance
                bestVotes = votes[span - 1 + distance]
            }
            if votes[span - 1 - distance] > bestVotes {
                best = -distance
                bestVotes = votes[span - 1 - distance]
            }
        }
        guard bestVotes > 0 else { return nil }

        let overlap = max(band.lowerBound, band.lowerBound - best)..<min(band.upperBound, band.upperBound - best)
        let distances = new.distances(overlap, to: old, from: overlap.lowerBound + best)
        var expected = 0
        var agreeing = 0
        for (row, distance) in zip(overlap, distances) where new.isDistinct[row] {
            expected += 1
            if distance <= tolerance {
                agreeing += 1
            }
        }
        guard
            agreeing >= minimumSupport,
            Double(agreeing) >= minimumAgreement * Double(expected)
        else { return nil }
        return best
    }

    private static func evenlySpread(_ rows: [Int], count: Int) -> [Int] {
        guard rows.count > count else { return rows }
        return (0..<count).map { rows[$0 * rows.count / count] }
    }

    static func fixedRows(
        from old: Signatures,
        to new: Signatures,
        shift: Int
    ) -> (header: Int, footer: Int)? {
        let height = new.rows
        let rows = max(0, -shift)..<min(height, height - shift)
        let moved = new.distances(rows, to: old, from: rows.lowerBound + shift)
        let stayed = new.distances(rows, to: old, from: rows.lowerBound)
        var first: Int?
        var last: Int?
        for (index, row) in rows.enumerated() where moved[index] <= tolerance && stayed[index] > tolerance {
            first = first ?? row
            last = row
        }
        guard let first, let last else { return nil }
        return shift > 0
            ? (header: first, footer: height - shift - last - 1)
            : (header: first + shift, footer: height - last - 1)
    }

    private func inPlaceChange(
        of signatures: Signatures,
        unchangedAbove top: Int,
        below bottom: Int
    ) -> Int? {
        guard let header, let footer, header < height - footer else { return nil }
        var distinct = 0
        for row in header..<height - footer where (row < top || row >= bottom) && signatures.isDistinct[row] {
            distinct += 1
        }
        return distinct >= Self.minimumSupport ? 0 : nil
    }

    func makeImage(colorSpace: CGColorSpace) -> CGImage? {
        guard !canvas.isEmpty else { return nil }
        let contentHeight = stitchedContentHeight
        let footerLength = (footer ?? 0) * rowLength
        var pixels = Data(capacity: contentHeight * rowLength + footerLength)
        pixels.append(canvas.prefix(contentHeight * rowLength))
        showLatestLook(in: &pixels, for: 0..<contentHeight)
        pixels.append(lastFrame.suffix(footerLength))
        return makeCGImage(from: pixels, colorSpace: colorSpace, shouldInterpolate: false)
    }

    func makeTailImage(maximumRows: Int, colorSpace: CGColorSpace) -> CGImage? {
        guard maximumRows > 0, stitchedContentHeight > 0 else { return nil }
        let contentHeight = stitchedContentHeight
        let rowCount = min(contentHeight, maximumRows)
        let startRow = contentHeight - rowCount
        let startByte = startRow * rowLength
        let byteCount = rowCount * rowLength
        var pixels = canvas.withUnsafeBytes { bytes in
            Data(bytes: bytes.baseAddress! + startByte, count: byteCount)
        }
        showLatestLook(in: &pixels, for: startRow..<contentHeight)
        return makeCGImage(from: pixels, colorSpace: colorSpace, shouldInterpolate: true)
    }

    func finishedRows(_ rows: Range<Int>) -> Data {
        let contentRows = rows.clamped(to: 0..<stitchedContentHeight)
        let footerRows = rows.clamped(to: stitchedContentHeight..<finishedHeight)
        var pixels = Data(capacity: (contentRows.count + footerRows.count) * rowLength)
        pixels.append(canvas[contentRows.lowerBound * rowLength..<contentRows.upperBound * rowLength])
        showLatestLook(in: &pixels, for: contentRows)
        let footerOffset = height - finishedHeight
        pixels.append(
            lastFrame[
                (footerRows.lowerBound + footerOffset) * rowLength..<(footerRows.upperBound + footerOffset) * rowLength
            ]
        )
        return pixels
    }

    private func makeCGImage(
        from pixels: Data,
        colorSpace: CGColorSpace,
        shouldInterpolate: Bool
    ) -> CGImage? {
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(
            width: width,
            height: pixels.count / rowLength,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: rowLength,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: shouldInterpolate,
            intent: .defaultIntent
        )
    }

    private func showLatestLook(in pixels: inout Data, for rows: Range<Int>) {
        let rowLength = rowLength
        let firstRow = max(canvasHeader ?? 0, rows.lowerBound)
        let contentRows = (header ?? 0)..<(height - (footer ?? 0))
        lastFrame.withUnsafeBytes { latest in
            pixels.withUnsafeMutableBytes { pixels in
                for y in contentRows {
                    let row = frameTop + y
                    guard
                        row >= firstRow, row < rows.upperBound,
                        abs(y - lastMiddle) <= canvasDistances[row]
                    else { continue }
                    pixels.baseAddress!
                        .advanced(by: (row - rows.lowerBound) * rowLength)
                        .copyMemory(from: latest.baseAddress! + y * rowLength, byteCount: rowLength)
                }
            }
        }
    }

    private var pictureContentHeight: Int {
        guard let footer else { return canvasHeight }
        let lastContentEnd = max(frameTop + height - footer, canvasHeader ?? 0, 0)
        let tailHeight = canvasHeight - lastContentEnd
        guard tailHeight > 0, tailHeight <= height else { return canvasHeight }

        let first = canvas.withUnsafeBytes { bytes in
            summarizer.signatures(
                of: Frame(
                    width: width,
                    height: 1,
                    bytesPerRow: rowLength,
                    pixels: bytes.baseAddress! + lastContentEnd * rowLength
                )
            )
        }
        guard first.values.max()! - first.values.min()! <= Self.tolerance else {
            return canvasHeight
        }
        guard tailHeight > 1 else { return lastContentEnd }

        let tail = canvas.withUnsafeBytes { bytes in
            summarizer.signatures(
                of: Frame(
                    width: width,
                    height: tailHeight - 1,
                    bytesPerRow: rowLength,
                    pixels: bytes.baseAddress! + (lastContentEnd + 1) * rowLength
                )
            )
        }
        let isBlank = (0..<(tailHeight - 1)).allSatisfy { tail.matches($0, first, 0) }
        return isBlank ? lastContentEnd : canvasHeight
    }
}
