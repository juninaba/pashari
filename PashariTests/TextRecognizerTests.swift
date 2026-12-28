import AppKit
import CoreText
import Testing

@testable import Pashari

@MainActor
struct TextRecognizerTests {
    @Test(arguments: [
        ["Copy screen text"],
        ["画面の文字をコピー"],
        ["Helvetica 日本語"],
        ["Copy screen text", "画面の文字をコピー"],
    ])
    func recognizesEnglishAndJapaneseInLineOrder(_ lines: [String]) async throws {
        let text = try await TextRecognizer.recognize(makeImage(rows: lines.map { [$0] }))

        #expect(text == lines.joined(separator: "\n"))
    }

    @Test(arguments: ["Settings 設定", "Download 完了", "Alice Smith 様", "GitHub Pull Request 確認"])
    func keepsTheJapaneseInAMostlyEnglishLine(line: String) async throws {
        let text = try await TextRecognizer.recognize(makeImage(rows: [[line]]))

        #expect(text == line)
    }

    @Test func keepsASCIIPunctuationInCode() async throws {
        let lines = ["if (count == 0) { return nil }", "save(image, to: folder);"]
        let font = try #require(NSFont(name: "Menlo", size: 26))
        let text = try #require(try await TextRecognizer.recognize(makeImage(rows: lines.map { [$0] }, font: font)))

        #expect(text.filter { !$0.isWhitespace } == lines.joined().filter { !$0.isWhitespace })
    }

    @Test func joinsSeparatedFragmentsOnTheSameLine() async throws {
        let image = makeImage(rows: [["File name", "Quarterly Report.pdf"], ["Save settings"]])
        let text = try await TextRecognizer.recognize(image)

        #expect(text == "File name Quarterly Report.pdf\nSave settings")
    }

    @Test func returnsNilForAnImageWithoutText() async throws {
        let text = try await TextRecognizer.recognize(makeImage(rows: []))

        #expect(text == nil)
    }

    @Test func recognizesTextAcrossATallScrollCaptureImage() async throws {
        let width = 1200
        let height = 5000
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let cut = TextRecognizer.tiles(forLength: height)[0].upperBound
        let placed: [(yFromTop: Int, text: String)] = [
            (120, "Top section"),
            (cut - 140, "Middle overlap 1"),
            (cut - 10, "Boundary line"),
            (4820, "最後の行"),
        ]
        let font = NSFont.systemFont(ofSize: 28)
        for item in placed {
            let string = NSAttributedString(
                string: item.text,
                attributes: [.font: font, .foregroundColor: NSColor.black]
            )
            context.textPosition = CGPoint(x: 40, y: height - item.yFromTop)
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }

        let text = try await TextRecognizer.recognize(context.makeImage()!)

        #expect(text == placed.map(\.text).joined(separator: "\n"))
    }

    @Test func prefersTheBandFartherFromTheCutForABoundaryLine() async throws {
        let width = 2000
        let height = 2650
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let line = "Sphinx of black quartz"
        let font = NSFont.systemFont(ofSize: 32)
        let string = NSAttributedString(string: line, attributes: [.font: font, .foregroundColor: NSColor.black])
        context.textPosition = CGPoint(x: 40, y: height - TextRecognizer.tiles(forLength: height)[0].upperBound + 2)
        CTLineDraw(CTLineCreateWithAttributedString(string), context)

        let text = try await TextRecognizer.recognize(context.makeImage()!)

        #expect(text == line)
    }

    @Test func recoversATallHeadlineSpanningBothOverlapCuts() async throws {
        let width = 1200
        let height = 4560
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        #expect(TextRecognizer.tiles(forLength: height)[1...2] == [1080..<2400, 2160..<3480])
        let font = NSFont.systemFont(ofSize: 320)
        let string = NSAttributedString(string: "日本語", attributes: [.font: font, .foregroundColor: NSColor.black])
        context.textPosition = CGPoint(x: 40, y: height - 2395)
        CTLineDraw(CTLineCreateWithAttributedString(string), context)

        let text = try await TextRecognizer.recognize(context.makeImage()!)

        #expect(text == "日本語")
    }

    @Test func copyingTextFromATallScrollCaptureThumbnailUsesVisionOCR() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }

        let width = 1200
        let height = 5000
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let placed: [(yFromTop: Int, text: String)] = [
            (120, "Scroll header"),
            (TextRecognizer.tiles(forLength: height)[0].upperBound - 10, "Middle section"),
            (4820, "スクロールの最後"),
        ]
        let font = NSFont.systemFont(ofSize: 28)
        for item in placed {
            let string = NSAttributedString(
                string: item.text,
                attributes: [.font: font, .foregroundColor: NSColor.black]
            )
            context.textPosition = CGPoint(x: 40, y: height - item.yFromTop)
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }

        var feedback: [TextCaptureFeedback] = []
        let controller = ThumbnailController(
            storage: CaptureStorage(rootDirectory: root.appending(path: "working")),
            showError: { error, _ in Issue.record(error) },
            pasteboard: pasteboard,
            showTextFeedback: { feedback.append($0) }
        )
        let screenshot = Screenshot(image: context.makeImage()!, scale: 2, capturedAt: Date())
        controller.show(screenshot)
        let card = try #require(controller.cards.first)
        defer { card.onClose?() }

        let menu = card.makeContextMenu()
        let copyTextIndex = try #require(menu.items.firstIndex { $0.title == String(localized: "Copy Text") })
        menu.performActionForItem(at: copyTextIndex)

        for _ in 0..<500 where feedback.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(feedback == [.copied])
        #expect(pasteboard.string(forType: .string) == placed.map(\.text).joined(separator: "\n"))
        #expect(controller.pendingCount == 1)
    }

    @Test func findsARepeatedCompanyNameInsideJapaneseText() async throws {
        let image = makeImage(rows: [["株式会社パシャリ"], ["発注先：株式会社パシャリです"]])
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 2, capturedAt: Date()))
        let source = CGRect(x: 10, y: 10, width: 180, height: 30)
        model.tool = .redact
        model.add(.redaction(source))
        await model.startSmartRedaction()?.value
        #expect(model.redactionReview?.terms == ["株式会社パシャリ"])

        let boxes = try #require(model.redactionReview?.boxes)
        #expect(boxes.count == 1)
        let match = try #require(boxes.first)
        #expect(match.contains(CGPoint(x: 180, y: 56)))
        #expect(!match.contains(CGPoint(x: 32, y: 56)))
        #expect(model.document.annotations.map(\.shape) == [.redaction(source)])
    }

    @Test(arguments: ["髙橋 健一", "Illinois Co."])
    func findsANameThatVisionReadsDifferentlyInEachLine(name: String) async throws {
        let scale: CGFloat = 2
        let lines: [(prefix: String, suffix: String, size: CGFloat)] = [
            ("", "", 13), ("担当は", "です", 11), ("Name: ", "", 16), ("(", ")", 20), ("", " 様", 13), ("To ", ", hello", 12),
        ]
        let size = CGSize(width: 520, height: 260)
        let context = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: scale, y: scale)
        var names: [CGRect] = []
        for (row, line) in lines.enumerated() {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: line.size), .foregroundColor: NSColor(white: 0.15, alpha: 1),
            ]
            let baseline = CGFloat(30 + row * 40)
            context.textPosition = CGPoint(x: 20, y: size.height - baseline)
            CTLineDraw(CTLineCreateWithAttributedString(
                NSAttributedString(string: line.prefix + name + line.suffix, attributes: attributes)
            ), context)
            let start = (line.prefix as NSString).size(withAttributes: attributes).width
            let width = (name as NSString).size(withAttributes: attributes).width
            names.append(CGRect(x: 20 + start, y: baseline - line.size * 0.7, width: width, height: line.size * 0.7))
        }
        let screenshot = Screenshot(image: context.makeImage()!, scale: scale, capturedAt: Date())
        let model = EditorModel(screenshot: screenshot)
        let source = names[0].insetBy(dx: -8, dy: -6)
        model.tool = .redact
        model.add(.redaction(source))
        await model.startSmartRedaction()?.value

        let boxes = try #require(model.redactionReview?.boxes)
        #expect(boxes.count == 5)
        #expect(model.redactionReview?.selected.count == 5)
        for name in names.dropFirst() {
            #expect(boxes.contains { $0.contains(CGPoint(x: name.midX, y: name.midY)) })
        }
    }

    @Test func findsBothOccurrencesFromPartOfALine() async throws {
        let image = makeImage(rows: [["Pashari team"], ["Pashari and Pashari"]])
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        let source = CGRect(x: 25, y: 24, width: 143, height: 52)
        model.tool = .redact
        model.add(.redaction(source))
        await model.startSmartRedaction()?.value

        let boxes = try #require(model.redactionReview?.boxes)
        #expect(boxes.count == 2)
        #expect(boxes.first?.contains(CGPoint(x: 80, y: 115)) == true)
        #expect(boxes.last?.contains(CGPoint(x: 320, y: 115)) == true)
    }

    @Test func coversTheLastLetterBeforeAComma() async throws {
        let font = NSFont.systemFont(ofSize: 42)
        let image = makeImage(rows: [["Naomi"], ["Contact: Naomi, VIP"]], height: 200, font: font)
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        let source = CGRect(x: 20, y: 18, width: 137, height: 60)
        model.tool = .redact
        model.add(.redaction(source))
        await model.startSmartRedaction()?.value

        let end = 30 + ("Contact: Naomi" as NSString).size(withAttributes: [.font: font]).width
        model.applySmartRedaction()
        let result = try model.flattened().image
        #expect(TestImages.pixel(of: result, x: Int(end) - 1, y: 114) == .init(red: 0, green: 0, blue: 0, alpha: 255))
        #expect(TestImages.pixel(of: result, x: Int(end) + 25, y: 114) == TestImages.pixel(of: image, x: Int(end) + 25, y: 114))
    }

    @Test func findsAndRedactsOnlyTheAnnPrefixOfAnnabelle() async throws {
        let font = NSFont.monospacedSystemFont(ofSize: 42, weight: .regular)
        let image = makeImage(rows: [["Annabelle"], ["Ann"], ["Belle"], ["Annabelle"]], height: 300, font: font)
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        let width = ("Ann" as NSString).size(withAttributes: [.font: font]).width
        let source = CGRect(x: 25, y: 24, width: width + 5, height: 52)
        model.tool = .redact
        model.add(.redaction(source))
        await model.startSmartRedaction()?.value

        #expect(model.redactionReview?.terms == ["Ann"])
        let boxes = try #require(model.redactionReview?.boxes)
        #expect(boxes.count == 2)
        #expect(boxes.first?.contains(CGPoint(x: 60, y: 115)) == true)
        let prefix = try #require(boxes.last)
        #expect(prefix.contains(CGPoint(x: 30 + width - 10, y: 245)))
        #expect(!prefix.contains(CGPoint(x: 30 + width + 10, y: 245)))

        model.applySmartRedaction()
        let result = try model.flattened().image
        #expect(TestImages.pixel(of: result, x: 60, y: 245) == .init(red: 0, green: 0, blue: 0, alpha: 255))
        let suffix = Int(30 + 2 * width)
        #expect(TestImages.pixel(of: result, x: suffix, y: 245) == TestImages.pixel(of: image, x: suffix, y: 245))
    }

    @Test func locatesRepeatedTextInACroppedRetinaScrollCaptureOnlyOnce() async throws {
        var rows = [[String]](repeating: [], count: 40)
        rows[0] = ["Pashari"]
        rows[2] = ["Pashari"]
        rows[36] = ["Project: Pashari"]
        let image = makeImage(rows: rows, height: 5000)
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 2, capturedAt: Date()))
        model.crop(to: CGRect(x: 10, y: 50, width: 470, height: 2450))
        model.tool = .redact
        model.add(.redaction(CGRect(x: 10, y: 75, width: 100, height: 30)))
        await model.startSmartRedaction()?.value

        let boxes = try #require(model.redactionReview?.boxes)
        #expect(boxes.count == 1)
        let match = try #require(boxes.first)
        #expect(match.contains(CGPoint(x: 120, y: 1195)))
        #expect(!match.contains(CGPoint(x: 30, y: 1195)))
        model.applySmartRedaction()

        model.tool = .select
        #expect(model.select(at: CGPoint(x: 30, y: 90)))
        await model.startSmartRedaction()?.value
        #expect(model.redactionReview?.boxes.isEmpty == true)
        #expect(model.redactionReview?.terms == ["Pashari"])
        #expect(model.redactionReview?.message == String(localized: "Check the image before sharing."))
    }

    private func makeImage(
        rows: [[String]], height: Int = 220, font: NSFont = .systemFont(ofSize: 42)
    ) -> CGImage {
        let context = CGContext(
            data: nil, width: 1000, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))

        for (row, fragments) in rows.enumerated() {
            for (column, text) in fragments.enumerated() {
                let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
                context.textPosition = CGPoint(x: 30 + column * 460, y: height - 65 - row * 65)
                CTLineDraw(CTLineCreateWithAttributedString(string), context)
            }
        }
        return context.makeImage()!
    }
}

struct TextLayoutTests {
    @Test func ordersRowsFromTopToBottomAndFragmentsFromLeftToRight() {
        let text = TextRecognizer.assemble([
            .init(" 下の行 ", CGRect(x: 0.2, y: 0.5, width: 0.3, height: 0.1)),
            .init("right", CGRect(x: 0.6, y: 0.81, width: 0.3, height: 0.1)),
            .init("left", CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.1)),
        ])

        #expect(text == "left right\n下の行")
    }

    @Test func whitespaceIsNotACopyableResult() {
        #expect(TextRecognizer.assemble([.init(" \n ", .zero)]) == nil)
    }

    @Test func addsJapaneseThatLanguageDetectionMissedWithoutTouchingOtherLines() {
        let first = CGRect(x: 0.1, y: 0.8, width: 0.4, height: 0.1)
        let second = CGRect(x: 0.1, y: 0.6, width: 0.4, height: 0.1)
        let third = CGRect(x: 0.1, y: 0.4, width: 0.4, height: 0.1)
        let fourth = CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.1)
        let fragments = TextRecognizer.comparing([
            .init("Settings E&r", first),
            .init("capture(rect)", second),
            .init("髙橋", third),
            .init("Dear Alice Smith #", fourth),
        ], with: [
            .init("Settings 設定", first),
            .init("capture（rect）", second),
            .init("高橋", third),
            .init("Smith 様", CGRect(x: 0.3, y: 0.2, width: 0.2, height: 0.1)),
        ])

        #expect(TextRecognizer.assemble(fragments) == "Settings 設定\ncapture(rect)\n髙橋\nDear Alice Smith #")
    }

    @Test func addsPostalMarksAndKeepsKorean() {
        let first = CGRect(x: 0.1, y: 0.8, width: 0.4, height: 0.1)
        let second = CGRect(x: 0.1, y: 0.6, width: 0.4, height: 0.1)
        let fragments = TextRecognizer.comparing(
            [.init("T150-0041", first), .init("전화 010-1234-5678", second)],
            with: [.init("〒150-0041", first), .init("豆 010-1234-5678", second)]
        )

        #expect(fragments.map(\.text) == ["전화 010-1234-5678", "〒150-0041"])
    }

    @Test func takesTheReadingThatKeepsAnAddressOrAnEqualsSign() {
        let first = CGRect(x: 0.1, y: 0.8, width: 0.4, height: 0.1)
        let second = CGRect(x: 0.1, y: 0.6, width: 0.4, height: 0.1)
        let fragments = TextRecognizer.comparing(
            [.init("連絡先：satoshicexample.jp", first), .init("TEL-080-9934-9590", second)],
            with: [.init("連絡先：satoshi@example.jp", first), .init("TEL=080-9934-9590", second)]
        )

        #expect(fragments.map(\.text) == ["連絡先：satoshi@example.jp", "TEL=080-9934-9590"])
    }

    @Test(arguments: [
        ("bob@acme.co.jpsales@acme.co.jp", "bob@acme.co.jp sales@acme.co.jp"),
        ("bob@acme.co.jp.sales@acme.co.jp", "bob@acme.co.jp、sales@acme.co.jp"),
        ("090-2628-6661090-5884-7867", "090-2628-6661 090-5884-7867"),
        ("宛先：bobCacme.co.jp 担当：sales@acme.co.jp", "宛先：bob@acme.co.jp 担当：sales@acme.co.jp"),
    ])
    func separatesAddressesAsTheJapaneseModelDoes(detected: String, japanese: String) throws {
        let line = CGRect(x: 0, y: 0.8, width: 0.01 * Double(japanese.count), height: 0.1)
        let reading = TextRecognizer.Fragment(japanese, line) { range in
            let start = japanese.distance(from: japanese.startIndex, to: range.lowerBound)
            return CGRect(x: 0.01 * Double(start), y: 0.8, width: 0.01 * Double(japanese[range].count), height: 0.1)
        }

        let fragment = try #require(TextRecognizer.comparing([.init(detected, line)], with: [reading]).first)
        #expect(fragment.text == japanese)
        let last = fragment.text.index(fragment.text.endIndex, offsetBy: -10)..<fragment.text.endIndex
        #expect(abs(try #require(fragment.bounds(for: last)).minX - 0.01 * Double(japanese.count - 10)) < 0.001)
    }

    @Test func ignoresASpaceInsideAnAddress() {
        let line = CGRect(x: 0.1, y: 0.8, width: 0.4, height: 0.1)
        let fragments = TextRecognizer.comparing([.init("yuki_sato@acme.co.jp", line)], with: [.init("yuki_ sato@acme.co.jp", line)])
        #expect(fragments.map(\.text) == ["yuki_sato@acme.co.jp"])
    }

    @Test func locatesTextThatRunsFromRightToLeft() throws {
        let line = CGRect(x: 0.1, y: 0.8, width: 0.4, height: 0.1)
        let text = "Phone 090"
        let reversed = TextRecognizer.Fragment(text, line) { range in
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            return CGRect(x: 0.48 - 0.02 * Double(start), y: 0.8, width: 0.02, height: 0.1)
        }

        let range = try #require(text.range(of: "090"))
        let fragments = TextRecognizer.comparing([.init(text, line)], with: [reversed])
        let box = try #require(fragments.first?.bounds(for: range))
        #expect(abs(box.minX - 0.32) < 0.001)
        #expect(abs(box.maxX - 0.38) < 0.001)

        let other = try #require(TextRecognizer.comparing([.init("Fhone 090", line)], with: [reversed]).first)
        let word = try #require(other.bounds(for: other.text.startIndex..<other.text.index(other.text.startIndex, offsetBy: 5)))
        #expect(abs(word.minX - 0.4) < 0.001)
        #expect(abs(word.maxX - 0.5) < 0.001)
    }

    @Test func takesALineThatTheJapaneseModelDivided() {
        func piece(_ text: String, _ x: ClosedRange<Double>) -> TextRecognizer.Fragment {
            .init(text, CGRect(x: x.lowerBound, y: 0.8, width: x.upperBound - x.lowerBound, height: 0.02))
        }
        let line = piece("Room 132 ## Tokyo 090-6107-1073", 0.1...0.5)
        let first = piece("Room 132 編集 Tokyo", 0.1...0.3)
        let joined = TextRecognizer.comparing([line], with: [piece("090-6107-1073", 0.32...0.5), first])
        #expect(joined.map(\.text) == ["Room 132 編集 Tokyo", "090-6107-1073"])

        let kept = TextRecognizer.comparing([line, piece("Edit", 0.52...0.6)], with: [first, piece("090-6107-1073 Edit", 0.32...0.6)])
        #expect(kept.map(\.text) == ["Room 132 ## Tokyo 090-6107-1073", "Edit"])

        let crossed = TextRecognizer.comparing(
            [piece("## 090-6107-1073 Tokyo ##", 0.1...0.4), piece("Admin", 0.42...0.5)],
            with: [piece("電話 090-6107-1073", 0.1...0.27), piece("Tokyo 編集 Admin", 0.29...0.5)]
        )
        #expect(Set(crossed.map(\.text)) == ["電話 090-6107-1073", "Tokyo 編集 Admin"])
    }

    @Test func addsAWordThatOnlyTheJapaneseModelFound() {
        let bounds = CGRect(x: 0.1, y: 0.8, width: 0.02, height: 0.1)
        #expect(TextRecognizer.comparing([], with: [.init("A", bounds)]).map(\.text) == ["A"])
    }

    @Test func takesCharacterPositionsAndCommasFromTheOtherReading() throws {
        let line = CGRect(x: 0.1, y: 0.8, width: 0.4, height: 0.1)
        let other = "xa@b.co,c@d.co"
        let fragments = TextRecognizer.comparing(
            [.init("a@b.co.c@d.co", line) { _ in line }],
            with: [.init(other, line) { range in
                let start = other.distance(from: other.startIndex, to: range.lowerBound)
                return CGRect(x: 0.1 + 0.02 * Double(start), y: 0.8, width: 0.02 * Double(other[range].count), height: 0.1)
            }]
        )

        let fragment = try #require(fragments.first)
        #expect(fragment.text == "a@b.co,c@d.co")
        let range = try #require(fragment.text.range(of: "c@d.co"))
        let box = try #require(fragment.bounds(for: range))
        #expect(abs(box.minX - 0.26) < 0.001)
        #expect(abs(box.maxX - 0.38) < 0.001)
    }

    @Test func tilesLeaveSmallImagesWholeAndDivideLargeOnesEqually() {
        #expect(TextRecognizer.tiles(forLength: 0).isEmpty)
        #expect(TextRecognizer.tiles(forLength: 1000) == [0..<1000])
        #expect(TextRecognizer.tiles(forLength: 1400) == [0..<1400])
        #expect(TextRecognizer.tiles(forLength: 1401) == [0..<821, 580..<1401])
        #expect(TextRecognizer.tiles(forLength: 2160) == [0..<1200, 960..<2160])
        #expect(TextRecognizer.tiles(forLength: 3840) == [0..<1140, 900..<2040, 1800..<2940, 2700..<3840])
    }

    @Test(arguments: [1401, 2560, 2561, 3024, 5120, 7680, 20_001])
    func tilesCoverTheWholeLengthWithEnoughOverlap(length: Int) {
        let tiles = TextRecognizer.tiles(forLength: length)
        #expect(tiles.first?.lowerBound == 0)
        #expect(tiles.last?.upperBound == length)
        #expect(tiles.allSatisfy { $0.count <= TextRecognizer.maximumTileSide })
        for (tile, next) in zip(tiles, tiles.dropFirst()) {
            #expect(tile.upperBound - next.lowerBound >= TextRecognizer.tileOverlap)
        }
    }

    @Test func mergeBandMapsCoordinatesDropsClippedEdgesAndDeduplicatesOverlaps() {
        let imageHeight = 4560
        let firstBand = 0..<2400
        let secondBand = 2160..<4560
        func box(top: CGFloat, height: CGFloat, x: CGFloat, width: CGFloat, in band: Range<Int>) -> CGRect {
            let bandHeight = CGFloat(band.count)
            let localBottomFromTop = (top + height) - CGFloat(band.lowerBound)
            let minY = (bandHeight - localBottomFromTop) / bandHeight
            return CGRect(x: x, y: minY, width: width, height: height / bandHeight)
        }

        var collected: [TextRecognizer.BandFragment] = []
        TextRecognizer.mergeBand([
            .init("Top line", box(top: 100, height: 30, x: 0.1, width: 0.3, in: firstBand)),
            .init("Shared left", box(top: 2200, height: 30, x: 0.1, width: 0.25, in: firstBand)),
            .init("Shared right", box(top: 2200, height: 30, x: 0.5, width: 0.25, in: firstBand)),
            .init("Garbled near edge", box(top: 2364, height: 30, x: 0.1, width: 0.3, in: firstBand)),
            .init("Clipped bottom", box(top: 2370, height: 30, x: 0.5, width: 0.3, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &collected)

        TextRecognizer.mergeBand([
            .init("Clipped top", box(top: 2160, height: 20, x: 0.1, width: 0.3, in: secondBand)),
            .init("Shared left garbled", box(top: 2201, height: 30, x: 0.1, width: 0.25, in: secondBand)),
            .init("Clean boundary", box(top: 2364, height: 30, x: 0.1, width: 0.3, in: secondBand)),
            .init("Whole boundary", box(top: 2370, height: 30, x: 0.5, width: 0.3, in: secondBand)),
            .init("Bottom line", box(top: 4400, height: 30, x: 0.1, width: 0.3, in: secondBand)),
        ], band: secondBand, imageHeight: imageHeight, into: &collected)

        let text = TextRecognizer.assemble(collected.map(\.fragment))
        #expect(text == "Top line\nShared left Shared right\nClean boundary Whole boundary\nBottom line")
    }

    @Test func mergeBandDoesNotReplaceAWholeLineWithAShorterFragment() {
        let imageHeight = 4560
        let firstBand = 0..<2400
        let secondBand = 2160..<4560
        func box(top: CGFloat, height: CGFloat, x: CGFloat, width: CGFloat, in band: Range<Int>) -> CGRect {
            let bandHeight = CGFloat(band.count)
            let localBottomFromTop = (top + height) - CGFloat(band.lowerBound)
            let minY = (bandHeight - localBottomFromTop) / bandHeight
            return CGRect(x: x, y: minY, width: width, height: height / bandHeight)
        }

        var collected: [TextRecognizer.BandFragment] = []
        TextRecognizer.mergeBand([
            .init("Quarterly Report", box(top: 2290, height: 30, x: 0.1, width: 0.4, in: firstBand)),
            .init("Quarterly earnings total: 5", box(top: 2328, height: 30, x: 0.1, width: 0.5, in: firstBand)),
            .init("Split near edge", box(top: 2364, height: 30, x: 0.1, width: 0.4, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &collected)

        TextRecognizer.mergeBand([
            .init("Quarterly", box(top: 2290, height: 30, x: 0.1, width: 0.18, in: secondBand)),
            .init("Quarterly earnings total:", box(top: 2328, height: 30, x: 0.1, width: 0.42, in: secondBand)),
            .init("Clean", box(top: 2364, height: 30, x: 0.1, width: 0.18, in: secondBand)),
            .init("Split", box(top: 2364, height: 30, x: 0.3, width: 0.2, in: secondBand)),
        ], band: secondBand, imageHeight: imageHeight, into: &collected)

        #expect(
            TextRecognizer.assemble(collected.map(\.fragment))
                == "Quarterly Report\nQuarterly earnings total: 5\nClean Split"
        )
    }

    @Test func mergeBandReplacesAShorterFragmentWithAFullSuperstring() {
        let imageHeight = 4560
        let firstBand = 0..<2400
        let secondBand = 2160..<4560
        func box(top: CGFloat, height: CGFloat, x: CGFloat, width: CGFloat, in band: Range<Int>) -> CGRect {
            let bandHeight = CGFloat(band.count)
            let localBottomFromTop = (top + height) - CGFloat(band.lowerBound)
            let minY = (bandHeight - localBottomFromTop) / bandHeight
            return CGRect(x: x, y: minY, width: width, height: height / bandHeight)
        }

        var collected: [TextRecognizer.BandFragment] = []
        TextRecognizer.mergeBand([
            .init("Summary", box(top: 2190, height: 30, x: 0.27, width: 0.18, in: firstBand)),
            .init("Quarterly", box(top: 2230, height: 30, x: 0.1, width: 0.18, in: firstBand)),
            .init("Alpha", box(top: 2260, height: 30, x: 0.1, width: 0.16, in: firstBand)),
            .init("Gamma", box(top: 2260, height: 30, x: 0.43, width: 0.17, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &collected)

        TextRecognizer.mergeBand([
            .init("Annual Summary", box(top: 2190, height: 30, x: 0.1, width: 0.35, in: secondBand)),
            .init("Quarterly Report", box(top: 2230, height: 30, x: 0.1, width: 0.40, in: secondBand)),
            .init("Alpha Beta Gamma", box(top: 2260, height: 30, x: 0.1, width: 0.50, in: secondBand)),
        ], band: secondBand, imageHeight: imageHeight, into: &collected)

        #expect(
            TextRecognizer.assemble(collected.map(\.fragment))
                == "Annual Summary\nQuarterly Report\nAlpha Gamma"
        )
    }

    @Test func mergeBandPreservesSplitFragmentsStraddlingOverlapMidpoint() {
        let imageHeight = 4560
        let firstBand = 0..<2400
        let secondBand = 2160..<4560
        func box(top: CGFloat, height: CGFloat, x: CGFloat, width: CGFloat, in band: Range<Int>) -> CGRect {
            let bandHeight = CGFloat(band.count)
            let localBottomFromTop = (top + height) - CGFloat(band.lowerBound)
            let minY = (bandHeight - localBottomFromTop) / bandHeight
            return CGRect(x: x, y: minY, width: width, height: height / bandHeight)
        }

        var oneToTwo: [TextRecognizer.BandFragment] = []
        TextRecognizer.mergeBand([
            .init("AB", box(top: 2265, height: 30, x: 0.1, width: 0.4, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &oneToTwo)
        TextRecognizer.mergeBand([
            .init("B", box(top: 2264, height: 30, x: 0.3, width: 0.2, in: secondBand)),
            .init("A", box(top: 2266, height: 30, x: 0.1, width: 0.2, in: secondBand)),
        ], band: secondBand, imageHeight: imageHeight, into: &oneToTwo)
        #expect(TextRecognizer.assemble(oneToTwo.map(\.fragment)) == "AB")

        var twoToOne: [TextRecognizer.BandFragment] = []
        TextRecognizer.mergeBand([
            .init("Left", box(top: 2264, height: 30, x: 0.1, width: 0.2, in: firstBand)),
            .init("Right", box(top: 2266, height: 30, x: 0.3, width: 0.2, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &twoToOne)
        TextRecognizer.mergeBand([
            .init("Left Right", box(top: 2265, height: 30, x: 0.1, width: 0.4, in: secondBand)),
        ], band: secondBand, imageHeight: imageHeight, into: &twoToOne)
        #expect(TextRecognizer.assemble(twoToOne.map(\.fragment)) == "Left Right")
    }

    @Test func bridgeBandCentersOnSyntheticCutWithinImageBounds() {
        #expect(TextRecognizer.bridgeBand(centeredAt: 2400, height: 1200, imageHeight: 4560) == 1800..<3000)
        #expect(TextRecognizer.bridgeBand(centeredAt: 2400, height: 1200, imageHeight: 2880) == 1680..<2880)
        #expect(TextRecognizer.bridgeBand(centeredAt: 500, height: 1200, imageHeight: 4560) == 0..<1200)
    }
}
