import AppKit
import CoreText
import Testing

@testable import Pashari

/// Readings of a 2560 px wide image with 10 px wide characters. The left
/// column ends at 1400 and the right one starts at 1160.
struct TextTilesTests {
    private let size = CGSize(width: 2560, height: 200)
    private let left = 0..<1400
    private let right = 1160..<2560
    private let email = "tanaka.ichiro.sales-team@mail.example.co.jp"
    private var overlap: ClosedRange<CGFloat> { 1160 / 2560...1400 / 2560 }

    @Test func columnsMatchTheTileLayout() {
        #expect(TextRecognizer.tiles(forLength: 2560) == [left, right])
    }

    /// The line is longer than the overlap, so both columns cut it off.
    @Test func joinsALongLineOnceAndLocatesTextAcrossTheJoin() throws {
        let line = "Please send the report to \(email) before Friday"
        let joined = join([read(line, at: 900, in: left)], [read(line, at: 900, in: right)])

        #expect(joined.map(\.text) == [line])
        let fragment = try #require(joined.first)
        for part in [email, "Please", "before Friday", "report to \(email)"] {
            let range = try #require(line.range(of: part))
            let box = try #require(fragment.bounds(for: range))
            let start = 900 + 10 * CGFloat(line.distance(from: line.startIndex, to: range.lowerBound))
            #expect(abs(box.minX * size.width - start) < 0.5)
            #expect(abs(box.maxX * size.width - start - 10 * CGFloat(part.count)) < 0.5)
        }
    }

    /// Vision gives one box to a whole word, so half of a cut word has a box
    /// that reaches past the join. The estimate must not stretch.
    @Test func estimatesCharactersOfAWordThatTheJoinDivides() throws {
        let joined = join(
            [read(email, at: 1000, in: left, wordBoxes: true)], [read(email, at: 1000, in: right, wordBoxes: true)]
        )

        #expect(joined.map(\.text) == [email])
        let boxes = try #require(joined.first).estimatedCharacterBoxes()
        #expect(boxes.count == email.count)
        for (offset, box) in boxes.enumerated() {
            #expect(abs(box.minX * size.width - 1000 - 10 * CGFloat(offset)) < 0.5)
        }
        #expect(joined.first?.bounds(for: email.startIndex..<email.endIndex)?.width == CGFloat(email.count) * 10 / size.width)
    }

    /// Each column can use another model and see cut letters as other ones.
    @Test func joinsReadingsThatDisagreeAboutCutLettersWidthsAndSpaces() {
        let joined = join(
            [reading("商品の合計（税込） 1,000,000円 をご本人に請l", at: 1120, in: left)],
            [reading("|(税込)1,000,000円をご本人に請求します", at: 1160, in: right)]
        )

        #expect(joined.count == 1)
        #expect(joined.first?.text.filter { $0 != " " } == "商品の合計（税込）1,000,000円をご本人に請求します")
    }

    @Test func keepsTheCountOfRepeatedDigits() {
        let digits = String(repeating: "1", count: 60)
        let joined = join([read(digits, at: 1000, in: left)], [read(digits, at: 1000, in: right)])

        #expect(joined.map(\.text) == [digits])
    }

    @Test func usesTheColumnWithTheWholeLineAndKeepsNeighboursApart() {
        let joined = join([
            read("Ends in the left column", at: 1000, in: left),
            read("starts right", at: 1300, y: 40, in: left),
            read("only left", at: 1200, y: 80, in: left),
            read("Whole in both", at: 1200, y: 120, in: left),
        ], [
            read("Ends in the left column", at: 1000, in: right),
            read("starts right", at: 1300, y: 40, in: right),
            read("next to it", at: 1500, y: 80, in: right),
            read("Whole in both", at: 1200, y: 120, in: right),
        ])

        #expect(
            TextRecognizer.assemble(joined)
                == "Ends in the left column\nstarts right\nonly left next to it\nWhole in both"
        )
        #expect(joined.count == 5)
    }

    /// Vision boxed the same line at 6 and 14 px height in two columns.
    @Test func matchesBoxesWithDifferentHeights() {
        let line = "Settings are saved automatically when you quit the app"
        let joined = join([read(line, at: 1000, height: 14, in: left)], [read(line, at: 1000, y: 4, height: 6, in: right)])

        #expect(joined.map(\.text) == [line])
    }

    /// A letter can be wider than the overlap, so neither column shows it.
    @Test func readsTheAreaAgainWhenTheColumnsDoNotAgree() {
        let first = reading("The quarterly report ???????????????????", at: 1000, in: left)
        let second = reading("!!!!!!!!!!!!!!!!!!is ready", at: 1160, in: right)
        let line = "The quarterly report of this year is ready"
        var asked: [CGRect] = []
        let joined = TextRecognizer.joinColumns([first], [second], overlap: overlap, imageSize: size) { bounds in
            asked.append(bounds)
            return ([reading(line, at: 1000, in: 0..<2560)], 0...1)
        }

        #expect(asked == [first.bounds.union(second.bounds)])
        #expect(joined.map(\.text) == [line])
    }

    /// The right column misread what follows the common text. Joining there
    /// would drop the number that the left column has.
    @Test func readsTheAreaAgainWhenOneColumnHasOtherTextInTheOverlap() {
        let line = "The payment was in customer 090-3073-2019 by phone"
        let joined = TextRecognizer.joinColumns(
            [read(line, at: 1030, in: left)], [reading("as in customer placed was placed paid", at: 1160, in: right)],
            overlap: overlap, imageSize: size
        ) { _ in ([reading(line, at: 1030, in: 0..<2560)], 0...1) }

        #expect(joined.map(\.text) == [line])
    }

    /// Both columns show the whole line, but Vision read one upside down.
    @Test func neverTakesAReadingThatIsUpsideDown() {
        let line = "090-1234-5678"
        let upsideDown = TextRecognizer.Fragment("8L9S-t871-060", read(line, at: 1200, in: left).bounds) { range in
            let start = "8L9S-t871-060".distance(from: "8L9S-t871-060".startIndex, to: range.lowerBound)
            return CGRect(x: CGFloat(1200 + 10 * (12 - start)) / 2560, y: 0.9, width: 10 / 2560, height: 0.1)
        }

        #expect(join([upsideDown], [read(line, at: 1200, in: right)]).map(\.text) == [line])
    }

    /// In an image that is upside down, every reading runs from right to left.
    @Test func joinsALineOfAnImageThatIsUpsideDown() throws {
        let line = "Please send the report to \(email) before Friday"
        // Flipping the image from left to right swaps the two columns.
        let joined = TextRecognizer.joinColumns(
            [read(line, at: 900, in: right).mirrored], [read(line, at: 900, in: left).mirrored],
            overlap: overlap, imageSize: size
        ) { _ in ([read(line, at: 900, in: 1060..<1500).mirrored], 1060 / 2560...1500 / 2560) }

        #expect(joined.map(\.text) == [line])
        let range = try #require(line.range(of: email))
        let box = try #require(joined.first?.mirrored.bounds(for: range))
        #expect(abs(box.minX * size.width - 1160) < 0.5)
        #expect(abs(box.width * size.width - 10 * CGFloat(email.count)) < 0.5)
    }

    /// Vision returns the pieces of such a line from right to left, and can
    /// skip a part that both columns have read.
    @Test func keepsWhatReadingAnUpsideDownLineAgainSkips() {
        let line = "Please send the report to \(email) before Friday"
        let columns = [read(line, at: 900, in: right).mirrored, read(line, at: 900, in: left).mirrored]
        let joined = TextRecognizer.joinColumns([columns[0]], [columns[1]], overlap: overlap, imageSize: size) { _ in
            let pieces = [1060..<1220, 1340..<1500].map { read(line, at: 900, in: $0).mirrored }
            return (pieces, 1060 / 2560...1500 / 2560)
        }

        #expect(joined.map(\.text) == columns.map(\.text))
    }

    /// The columns saw only two separate pieces of the line.
    @Test func dropsPiecesOfALineThatReadingAgainCompleted() {
        let line = "Password reset for user tanaka"
        let joined = TextRecognizer.joinColumns(
            [reading("Passw", at: 1350, in: left)], [reading("t for user tanaka", at: 1480, in: right)],
            overlap: overlap, imageSize: size
        ) { _ in ([reading(line, at: 1350, in: 0..<2560)], 0...1) }

        #expect(joined.map(\.text) == [line])
    }

    @Test func neverDropsALineThatNothingCanJoin() {
        let first = String(repeating: "ab", count: 20)
        let second = String(repeating: "cd", count: 20)
        // Both cover 1160 to 1400, so the line changes sides at 1280.
        let joined = join([reading(first, at: 1000, in: left)], [reading(second, at: 1160, in: right)], rereads: 1)
        #expect(joined.map(\.text) == [String(first.prefix(28)) + String(second.suffix(28))])

        // Reading again found only the two ends.
        let ends = [reading("ab", at: 1000, in: left), reading("cd", at: 1540, in: right)]
        let gap = TextRecognizer.joinColumns(
            [reading(first, at: 1000, in: left)], [reading(second, at: 1160, in: right)],
            overlap: overlap, imageSize: size
        ) { _ in (ends, 0...1) }
        #expect(gap.map(\.text) == joined.map(\.text))

        // Only one column noticed the text, and cut it off.
        let cut = join([reading("Only the left colu", at: 1220, in: left)], [], rereads: 1)
        #expect(cut.map(\.text) == ["Only the left colu"])
    }

    @Test func joinsALineAcrossThreeColumns() throws {
        let size = CGSize(width: 3000, height: 40)
        let columns = TextRecognizer.tiles(forLength: 3000)
        let line = (0..<28).map { "item\($0 + 10)" }.joined(separator: " ")
        let image = try #require(CGContext(
            data: nil, width: 3000, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )?.makeImage())
        var remaining = columns
        let result = try TextRecognizer.recognizeColumns(in: image) { crop in
            let column = remaining.removeFirst()
            #expect(crop.width == column.count)
            // In the coordinates of the column, as Vision returns them.
            let first = max(0, (column.lowerBound - 500 + 9) / 10)
            let last = min(line.count, (column.upperBound - 500) / 10)
            let text = String(line.dropFirst(first).prefix(last - first))
            let width = CGFloat(column.count)
            let start = CGFloat(500 + first * 10 - column.lowerBound)
            return [fragment(text, x: start / width, character: 10 / width, y: 0.25, height: 0.5)]
        }

        #expect(result.map(\.text) == [line])
        let range = try #require(line.range(of: "item30"))
        let box = try #require(result.first?.bounds(for: range))
        #expect(abs(box.minX * size.width - 500 - 20 * 70) < 0.5)
        #expect(abs(box.width * size.width - 60) < 0.5)
    }

    // MARK: - Helpers

    private func join(
        _ first: [TextRecognizer.Fragment], _ second: [TextRecognizer.Fragment], rereads: Int = 0
    ) -> [TextRecognizer.Fragment] {
        var count = 0
        let result = TextRecognizer.joinColumns(first, second, overlap: overlap, imageSize: size) { _ in
            count += 1
            return ([], overlap)
        }
        #expect(count == rereads)
        return result
    }

    /// What a column shows of a line that starts at `x` in the image.
    private func read(
        _ line: String, at x: Int, y: CGFloat = 0, height: CGFloat = 20, in column: Range<Int>, wordBoxes: Bool = false
    ) -> TextRecognizer.Fragment {
        let first = max(0, (column.lowerBound - x + 9) / 10)
        let last = min(line.count, (column.upperBound - x) / 10)
        let text = String(line.dropFirst(first).prefix(last - first))
        return reading(text, at: x + first * 10, y: y, height: height, in: column, wordBoxes: wordBoxes)
    }

    private func reading(
        _ text: String, at x: Int, y: CGFloat = 0, height: CGFloat = 20, in column: Range<Int>, wordBoxes: Bool = false
    ) -> TextRecognizer.Fragment {
        fragment(
            text, x: CGFloat(x) / size.width, character: 10 / size.width,
            y: 1 - (y + height) / size.height, height: height / size.height, wordBoxes: wordBoxes
        )
    }

    private func fragment(
        _ text: String, x: CGFloat, character: CGFloat, y: CGFloat, height: CGFloat, wordBoxes: Bool = false
    ) -> TextRecognizer.Fragment {
        let bounds = CGRect(x: x, y: y, width: character * CGFloat(text.count), height: height)
        return .init(text, bounds) { range in
            if text[range].allSatisfy(\.isWhitespace) { return nil }
            if wordBoxes { return bounds }
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            return CGRect(
                x: x + CGFloat(start) * character, y: y,
                width: CGFloat(text[range].count) * character, height: height
            )
        }
    }
}

/// The real recognizer on images that need several columns. CI cannot load
/// Vision's models and skips `TextRecognizerTests`, so these belong there.
extension TextRecognizerTests {
    private static let wideWidth = 3000
    private static let cut = TextRecognizer.tiles(forLength: wideWidth)[1].lowerBound

    @Test func readsLinesAcrossAColumnCutOnce() async throws {
        let lines = [
            "Contact tanaka.ichiro@mail.example.co.jp for details",
            "会議は明日の午後2時から第3会議室で行います。",
            "Call 090-1234-5678 today",
            "Settings are saved automatically when you quit",
        ]
        let (image, _) = makeWideImage(lines) { index, width in CGFloat(Self.cut + 120) - width * (0.3 + 0.15 * CGFloat(index)) }
        let text = try await TextRecognizer.recognize(image)

        #expect(text == lines.joined(separator: "\n"))
    }

    /// Wider than one tile, so no column shows both ends.
    @Test func readsALineThatIsLongerThanATile() async throws {
        let line = "Click the thumbnail to open the editor and share what you have captured with your team. "
            + "Settings are saved automatically when you quit, and the quick brown fox jumps over the lazy dog."
        let (image, starts) = makeWideImage([line]) { _, _ in 200 }
        #expect(CGFloat(TextRecognizer.maximumTileSide) < starts[0].upperBound - starts[0].lowerBound)

        #expect(try await TextRecognizer.recognize(image) == line)
    }

    /// A match in the wrong place would leave the text readable.
    @Test func redactsRepeatedTextOnEveryColumnCut() async throws {
        let lines = Array(repeating: "Quarterly project report", count: 4)
        let (image, spans) = makeWideImage(lines) { index, width in
            // Source, first cut, second cut, last column.
            [200, CGFloat(Self.cut + 120) - width / 2, CGFloat(Self.wideWidth - Self.cut - 120) - width / 2, 2500][index]
        }
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 2, capturedAt: Date()))
        let first = spans[0]
        let source = CGRect(
            x: first.lowerBound / 2 - 5, y: 10, width: (first.upperBound - first.lowerBound) / 2 + 10, height: 30
        )
        model.tool = .redact
        model.add(.redaction(source))
        await model.startSmartRedaction()?.value
        #expect(model.redactionReview?.boxes.count == 3)
        model.applySmartRedaction()

        let pixel = TestImages.pixelReader(for: try model.flattened().image)
        let black = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 255)
        for (index, span) in spans.enumerated() {
            let y = 60 + index * 80 - 9
            for x in stride(from: Int(span.lowerBound) + 2, to: Int(span.upperBound) - 2, by: 5) {
                #expect(pixel(x, y) == black)
            }
            for x in [Int(span.lowerBound) - 30, Int(span.upperBound) + 30] {
                #expect(pixel(x, y) == TestImages.pixel(of: image, x: x, y: y))
            }
        }
    }

    /// Part of a word needs a box for each character, on the join as well.
    @Test func redactsOnlyThePrefixOfAWordOnAColumnCut() async throws {
        let (image, spans) = makeWideImage(["Ann", "Annabelle"], font: .monospacedSystemFont(ofSize: 48, weight: .regular)) {
            index, width in index == 0 ? 200 : CGFloat(Self.cut + 120) - width / 2
        }
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        let source = CGRect(x: spans[0].lowerBound - 5, y: 15, width: spans[0].upperBound - spans[0].lowerBound + 10, height: 60)
        model.tool = .redact
        model.add(.redaction(source))
        await model.startSmartRedaction()?.value

        let boxes = try #require(model.redactionReview?.boxes)
        let prefix = try #require(boxes.first)
        #expect(boxes.count == 1)
        let character = (spans[1].upperBound - spans[1].lowerBound) / 9
        #expect(prefix.minX <= spans[1].lowerBound + 2)
        #expect(abs(prefix.maxX - spans[1].lowerBound - 3 * character) < character / 4)
    }

    private func makeWideImage(
        _ lines: [String], font: NSFont = .systemFont(ofSize: 26), x: (Int, CGFloat) -> CGFloat
    ) -> (image: CGImage, spans: [Range<CGFloat>]) {
        let height = 80 * lines.count + 20
        let context = CGContext(
            data: nil, width: Self.wideWidth, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: Self.wideWidth, height: height))
        let spans = lines.enumerated().map { index, text -> Range<CGFloat> in
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: text, attributes: [.font: font, .foregroundColor: NSColor.black]
            ))
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            let start = x(index, width)
            context.textPosition = CGPoint(x: start, y: CGFloat(height - 60 - index * 80))
            CTLineDraw(line, context)
            return start..<(start + width)
        }
        return (context.makeImage()!, spans)
    }
}
