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

        // Top, band-overlap boundary (~2300px from top), and bottom of a tall scroll capture.
        let placed: [(yFromTop: Int, text: String)] = [
            (120, "Top section"),
            (2260, "Middle overlap 1"),
            (2390, "Boundary line"),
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
        // Sits right on band 0's bottom cut (y = 2400), but well inside band 1 (250..<2650).
        context.textPosition = CGPoint(x: 40, y: height - 2398)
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

        // Tall enough (~320px) to touch both band 0's bottom cut (2400) and band 1's top cut (2160).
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
            (2390, "Middle section"),
            (4820, "スクロール末尾"),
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
        model.add(.redaction(source))
        await model.startSmartRedaction(.sameText(under: source))?.value

        let boxes = try #require(model.redactionReview?.boxes)
        #expect(boxes.count == 1)
        let match = try #require(boxes.first)
        #expect(match.contains(CGPoint(x: 180, y: 56)))
        #expect(!match.contains(CGPoint(x: 32, y: 56)))
        #expect(model.document.annotations.map(\.shape) == [.redaction(source)])
    }

    @Test func findsBothOccurrencesFromPartOfALine() async throws {
        let image = makeImage(rows: [["Pashari team"], ["Pashari and Pashari"]])
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        let source = CGRect(x: 25, y: 24, width: 143, height: 52)
        model.add(.redaction(source))
        await model.startSmartRedaction(.sameText(under: source))?.value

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
        model.add(.redaction(source))
        await model.startSmartRedaction(.sameText(under: source))?.value

        let end = 30 + ("Contact: Naomi" as NSString).size(withAttributes: [.font: font]).width
        model.applySmartRedaction()
        let result = try model.flattened().image
        // Check the background just beyond the i as well as the name itself.
        #expect(TestImages.pixel(of: result, x: Int(end) - 1, y: 114) == .init(red: 0, green: 0, blue: 0, alpha: 255))
        #expect(TestImages.pixel(of: result, x: Int(end) + 25, y: 114) == TestImages.pixel(of: image, x: Int(end) + 25, y: 114))
    }

    @Test func findsAndRedactsOnlyTheAnnPrefixOfAnnabelle() async throws {
        let font = NSFont.monospacedSystemFont(ofSize: 42, weight: .regular)
        let image = makeImage(rows: [["Annabelle"], ["Ann"], ["Belle"], ["Annabelle"]], height: 300, font: font)
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        let width = ("Ann" as NSString).size(withAttributes: [.font: font]).width
        let source = CGRect(x: 25, y: 24, width: width + 5, height: 52)
        model.add(.redaction(source))
        await model.startSmartRedaction(.sameText(under: source))?.value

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

    @Test func coversTheEmailPrefixAndTheStreetNumberInTheExport() async throws {
        let image = makeImage(rows: [["james.o'brien＠example.com"], ["〒105-0011 東京都港区芝公園 4-2-8"]])
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        await model.startSmartRedaction(.personalInfo)?.value
        model.applySmartRedaction()

        let result = try model.flattened().image
        let black = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 255)
        #expect(TestImages.pixel(of: result, x: 45, y: 50) == black)
        #expect(TestImages.pixel(of: result, x: 675, y: 115) == black)
    }

    @Test func keepsAnAddressAndPhoneIndependentlySelectableAndFindsAFullWidthEmail() async throws {
        let image = makeImage(rows: [
            ["〒100-0001 東京都千代田区千代田1-1／電話：090-1234-5678"],
            ["info＠example.com"],
        ], width: 1400)
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        await model.startSmartRedaction(.personalInfo)?.value

        let boxes = try #require(model.redactionReview?.boxes)
        #expect(boxes.count == 3)
        let phone = CGPoint(x: 990, y: 50)
        model.redactionReview?.toggle(at: phone)
        #expect(model.redactionReview?.selected == [0, 2])
        model.applySmartRedaction()
        let redactions = model.document.annotations.map(\.bounds)
        #expect(redactions.contains { $0.contains(CGPoint(x: 430, y: 50)) })
        #expect(redactions.contains { $0.contains(CGPoint(x: 200, y: 115)) })
        #expect(!redactions.contains { $0.contains(phone) })
    }

    @Test func keepsTheFirstDigitOfAnExcludedPhoneNumberVisible() async throws {
        let postcode = "〒150-0041"
        let font = NSFont.systemFont(ofSize: 42)
        let image = makeImage(rows: [[postcode + " 0120-123-456"]], font: font)
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        await model.startSmartRedaction(.personalInfo)?.value

        let boxes = try #require(model.redactionReview?.boxes)
        #expect(boxes.count == 2)
        let box = try #require(boxes.first)
        // The right edge should fall in the space, not inside either number.
        let end = 30 + (postcode as NSString).size(withAttributes: [.font: font]).width
        let next = 30 + ((postcode + " ") as NSString).size(withAttributes: [.font: font]).width
        #expect(box.maxX >= end - 1)
        #expect(box.maxX <= next + 1)
    }

    @Test func locatesAnEmailInACroppedRetinaScrollCaptureOnlyOnce() async throws {
        var rows = [[String]](repeating: [], count: 40)
        rows[0] = ["outside@example.com"]
        rows[36] = ["Email: hello@example.com"]
        let image = makeImage(rows: rows, height: 5000)
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 2, capturedAt: Date()))
        model.crop(to: CGRect(x: 10, y: 50, width: 470, height: 2450))
        await model.startSmartRedaction(.personalInfo)?.value

        let boxes = try #require(model.redactionReview?.boxes)
        #expect(boxes.count == 1)
        let match = try #require(boxes.first)
        #expect(match.contains(CGPoint(x: 150, y: 1195)))
        #expect(!match.contains(CGPoint(x: 30, y: 1195)))
        model.applySmartRedaction()
        await model.startSmartRedaction(.personalInfo)?.value
        #expect(model.redactionReview?.boxes.isEmpty == true)
    }

    /// Runs the whole path from pixels to boxes: a range that is right in the
    /// text can still leave part of the value visible.
    @Test(arguments: [false, true])
    func coversEveryPixelOfDetailsWithAFixedShape(monospaced: Bool) async throws {
        let font = monospaced ? NSFont.monospacedSystemFont(ofSize: 26, weight: .regular) : .systemFont(ofSize: 26)
        let cases: [(label: String, value: String)] = [
            ("カード番号 ", "4111-1111-1111-1111"), ("CVC ", "123"),
            ("", "ghp_16C7e42F292c6912E7710c838347Ae178B4a"), ("password: ", "hunter2!"),
            ("サーバー ", "192.168.10.254"), ("生年月日 ", "1990年4月12日"),
            ("口座番号 普通 ", "1234567"), ("免許証番号 ", "123456789012"),
            ("", "https://example.com/reset?token=abc123XYZ"),
            // These stay visible.
            ("注文番号 1234567890", ""), ("在庫 100-2000件", ""),
        ]
        let image = makeImage(rows: cases.map { [$0.label + $0.value] }, height: 65 * cases.count + 40, font: font)
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        await model.startSmartRedaction(.personalInfo)?.value
        #expect(model.redactionReview?.boxes.count == 9)
        model.applySmartRedaction()
        let result = try model.flattened().image

        // Boxes are solid black, so the background must be gone as well.
        let black = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 255)
        for (row, (label, value)) in cases.enumerated() where !value.isEmpty {
            let left = 30 + (label as NSString).size(withAttributes: [.font: font]).width
            let right = left + (value as NSString).size(withAttributes: [.font: font]).width
            let baseline = 65 + row * 65
            for x in stride(from: Int(left) + 2, to: Int(right) - 2, by: 2) {
                let covered = stride(from: baseline - 18, through: baseline + 4, by: 2).allSatisfy {
                    TestImages.pixel(of: result, x: x, y: $0) == black
                }
                #expect(covered, "\(value) shows at x \(x)")
            }
        }
    }

    /// Needs macOS 26 with Apple Intelligence turned on.
    @Test(.enabled(if: PersonNameFinder.isAvailable))
    func findsNamesWithTheLanguageModel() async throws {
        let image = makeImage(rows: [["氏名 山田 太郎"], ["会社 株式会社サンプル"]])
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        await model.startSmartRedaction(.personalInfo)?.value
        let boxes = try #require(model.redactionReview?.boxes)
        let font = NSFont.systemFont(ofSize: 42)
        let left = 30 + ("氏名 " as NSString).size(withAttributes: [.font: font]).width
        let right = 30 + ("氏名 山田 太郎" as NSString).size(withAttributes: [.font: font]).width
        #expect(boxes.count == 1)
        #expect(boxes.first.map { $0.minX <= left + 2 && $0.maxX >= right - 2 } == true)
    }

    private func makeImage(
        rows: [[String]], width: Int = 1000, height: Int = 220, font: NSFont = .systemFont(ofSize: 42)
    ) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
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

    @Test func bandsLeaveShortImagesWholeAndOverlapTallImages() {
        #expect(TextRecognizer.bands(forHeight: 0).isEmpty)
        #expect(TextRecognizer.bands(forHeight: 1000) == [0..<1000])
        #expect(TextRecognizer.bands(forHeight: 2400) == [0..<2400])
        #expect(TextRecognizer.bands(forHeight: 2401) == [0..<2400, 1..<2401])
        #expect(TextRecognizer.bands(forHeight: 2880) == [0..<2400, 480..<2880])
        #expect(TextRecognizer.bands(forHeight: 4560) == [0..<2400, 2160..<4560])
        #expect(TextRecognizer.bands(forHeight: 5000) == [0..<2400, 2160..<4560, 2600..<5000])
    }

    @Test func mergeBandMapsCoordinatesDropsClippedEdgesAndDeduplicatesOverlaps() {
        let imageHeight = 4560
        let firstBand = 0..<2400
        let secondBand = 2160..<4560
        // Helper to express a box in top-down full-image pixels inside a band's Vision coords.
        func box(top: CGFloat, height: CGFloat, x: CGFloat, width: CGFloat, in band: Range<Int>) -> CGRect {
            let bandHeight = CGFloat(band.count)
            let localBottomFromTop = (top + height) - CGFloat(band.lowerBound)
            let minY = (bandHeight - localBottomFromTop) / bandHeight
            return CGRect(x: x, y: minY, width: width, height: height / bandHeight)
        }

        var collected: [TextRecognizer.BandFragment] = []
        TextRecognizer.mergeBand([
            .init("Top line", box(top: 100, height: 30, x: 0.1, width: 0.3, in: firstBand)),
            // Closer to band 1's top cut than band 0's bottom cut -> band 0 wins.
            .init("Shared left", box(top: 2200, height: 30, x: 0.1, width: 0.25, in: firstBand)),
            .init("Shared right", box(top: 2200, height: 30, x: 0.5, width: 0.25, in: firstBand)),
            // Near band 0's bottom cut (6px away) -> replaced by band 1's cleaner read.
            .init("Garbled near edge", box(top: 2364, height: 30, x: 0.1, width: 0.3, in: firstBand)),
            // Clipped at the bottom edge of band 0 (0px away) -> dropped here.
            .init("Clipped bottom", box(top: 2370, height: 30, x: 0.5, width: 0.3, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &collected)

        TextRecognizer.mergeBand([
            // Clipped at the top edge of band 1 (0px away) -> dropped here.
            .init("Clipped top", box(top: 2160, height: 20, x: 0.1, width: 0.3, in: secondBand)),
            // Near band 1's top cut (41px away) vs band 0 (170px away) -> band 0 stays.
            .init("Shared left garbled", box(top: 2201, height: 30, x: 0.1, width: 0.25, in: secondBand)),
            // Far from band 1's top cut (204px away) vs band 0 (6px away) -> replaces band 0.
            .init("Clean boundary", box(top: 2364, height: 30, x: 0.1, width: 0.3, in: secondBand)),
            // Full unclipped copy of the line that touched band 0's bottom edge -> kept here.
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
        // Sits 80px above band 0's bottom cut; band 1 is farther (130px) but only sees "Quarterly".
        TextRecognizer.mergeBand([
            .init("Quarterly Report", box(top: 2290, height: 30, x: 0.1, width: 0.4, in: firstBand)),
            // Sits 42px above band 0's bottom cut vs 168px below band 1's top cut, with 84% width coverage:
            // only the 1-to-1 substring guard preserves the full line here.
            .init("Quarterly earnings total: 5", box(top: 2328, height: 30, x: 0.1, width: 0.5, in: firstBand)),
            // Sits 6px above band 0's bottom cut; band 1 splits it into two fragments covering the whole width.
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
            // Band 0 is farther from its cut (180px vs 30px) but only recognized the trailing word.
            .init("Summary", box(top: 2190, height: 30, x: 0.27, width: 0.18, in: firstBand)),
            // Band 0 is farther from its cut (140px vs 70px) but only recognized the prefix.
            .init("Quarterly", box(top: 2230, height: 30, x: 0.1, width: 0.18, in: firstBand)),
            // Band 0 is farther from its cut (110px vs 100px); many-to-1 must not use the 1-to-1 superstring bypass
            // even when both priors are substrings covering < 75% of the incoming width (~66%).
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

        // Band 0 reads one box AB at edgeDistance 105; band 1 splits into B (104) and A (106).
        var oneToTwo: [TextRecognizer.BandFragment] = []
        TextRecognizer.mergeBand([
            .init("AB", box(top: 2265, height: 30, x: 0.1, width: 0.4, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &oneToTwo)
        TextRecognizer.mergeBand([
            .init("B", box(top: 2264, height: 30, x: 0.3, width: 0.2, in: secondBand)),
            .init("A", box(top: 2266, height: 30, x: 0.1, width: 0.2, in: secondBand)),
        ], band: secondBand, imageHeight: imageHeight, into: &oneToTwo)
        #expect(TextRecognizer.assemble(oneToTwo.map(\.fragment)) == "AB")

        // Reverse: band 0 reads Left (106) and Right (104); band 1 merges them at edgeDistance 105.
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
        #expect(TextRecognizer.bridgeBand(centeredAt: 2400, imageHeight: 4560) == 1200..<3600)
        #expect(TextRecognizer.bridgeBand(centeredAt: 2400, imageHeight: 2880) == 480..<2880)
        #expect(TextRecognizer.bridgeBand(centeredAt: 600, imageHeight: 4560) == 0..<2400)
    }
}
