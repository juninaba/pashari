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

    private func makeImage(rows: [[String]]) -> CGImage {
        let context = CGContext(
            data: nil, width: 1000, height: 220, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))

        let font = NSFont.systemFont(ofSize: 42)
        for (row, fragments) in rows.enumerated() {
            for (column, text) in fragments.enumerated() {
                let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
                context.textPosition = CGPoint(x: 30 + column * 460, y: 155 - row * 65)
                CTLineDraw(CTLineCreateWithAttributedString(string), context)
            }
        }
        return context.makeImage()!
    }
}

struct TextLayoutTests {
    @Test func ordersRowsFromTopToBottomAndFragmentsFromLeftToRight() {
        let text = TextRecognizer.assemble([
            (" 下の行 ", CGRect(x: 0.2, y: 0.5, width: 0.3, height: 0.1)),
            ("right", CGRect(x: 0.6, y: 0.81, width: 0.3, height: 0.1)),
            ("left", CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.1)),
        ])

        #expect(text == "left right\n下の行")
    }

    @Test func whitespaceIsNotACopyableResult() {
        #expect(TextRecognizer.assemble([(" \n ", .zero)]) == nil)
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
            ("Top line", box(top: 100, height: 30, x: 0.1, width: 0.3, in: firstBand)),
            // Closer to band 1's top cut than band 0's bottom cut -> band 0 wins.
            ("Shared left", box(top: 2200, height: 30, x: 0.1, width: 0.25, in: firstBand)),
            ("Shared right", box(top: 2200, height: 30, x: 0.5, width: 0.25, in: firstBand)),
            // Near band 0's bottom cut (6px away) -> replaced by band 1's cleaner read.
            ("Garbled near edge", box(top: 2364, height: 30, x: 0.1, width: 0.3, in: firstBand)),
            // Clipped at the bottom edge of band 0 (0px away) -> dropped here.
            ("Clipped bottom", box(top: 2370, height: 30, x: 0.5, width: 0.3, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &collected)

        TextRecognizer.mergeBand([
            // Clipped at the top edge of band 1 (0px away) -> dropped here.
            ("Clipped top", box(top: 2160, height: 20, x: 0.1, width: 0.3, in: secondBand)),
            // Near band 1's top cut (41px away) vs band 0 (170px away) -> band 0 stays.
            ("Shared left garbled", box(top: 2201, height: 30, x: 0.1, width: 0.25, in: secondBand)),
            // Far from band 1's top cut (204px away) vs band 0 (6px away) -> replaces band 0.
            ("Clean boundary", box(top: 2364, height: 30, x: 0.1, width: 0.3, in: secondBand)),
            // Full unclipped copy of the line that touched band 0's bottom edge -> kept here.
            ("Whole boundary", box(top: 2370, height: 30, x: 0.5, width: 0.3, in: secondBand)),
            ("Bottom line", box(top: 4400, height: 30, x: 0.1, width: 0.3, in: secondBand)),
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
            ("Quarterly Report", box(top: 2290, height: 30, x: 0.1, width: 0.4, in: firstBand)),
            // Sits 42px above band 0's bottom cut vs 168px below band 1's top cut, with 84% width coverage:
            // only the 1-to-1 substring guard preserves the full line here.
            ("Quarterly earnings total: 5", box(top: 2328, height: 30, x: 0.1, width: 0.5, in: firstBand)),
            // Sits 6px above band 0's bottom cut; band 1 splits it into two fragments covering the whole width.
            ("Split near edge", box(top: 2364, height: 30, x: 0.1, width: 0.4, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &collected)

        TextRecognizer.mergeBand([
            ("Quarterly", box(top: 2290, height: 30, x: 0.1, width: 0.18, in: secondBand)),
            ("Quarterly earnings total:", box(top: 2328, height: 30, x: 0.1, width: 0.42, in: secondBand)),
            ("Clean", box(top: 2364, height: 30, x: 0.1, width: 0.18, in: secondBand)),
            ("Split", box(top: 2364, height: 30, x: 0.3, width: 0.2, in: secondBand)),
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
            ("Summary", box(top: 2190, height: 30, x: 0.27, width: 0.18, in: firstBand)),
            // Band 0 is farther from its cut (140px vs 70px) but only recognized the prefix.
            ("Quarterly", box(top: 2230, height: 30, x: 0.1, width: 0.18, in: firstBand)),
            // Band 0 is farther from its cut (110px vs 100px); many-to-1 must not use the 1-to-1 superstring bypass
            // even when both priors are substrings covering < 75% of the incoming width (~66%).
            ("Alpha", box(top: 2260, height: 30, x: 0.1, width: 0.16, in: firstBand)),
            ("Gamma", box(top: 2260, height: 30, x: 0.43, width: 0.17, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &collected)

        TextRecognizer.mergeBand([
            ("Annual Summary", box(top: 2190, height: 30, x: 0.1, width: 0.35, in: secondBand)),
            ("Quarterly Report", box(top: 2230, height: 30, x: 0.1, width: 0.40, in: secondBand)),
            ("Alpha Beta Gamma", box(top: 2260, height: 30, x: 0.1, width: 0.50, in: secondBand)),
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
            ("AB", box(top: 2265, height: 30, x: 0.1, width: 0.4, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &oneToTwo)
        TextRecognizer.mergeBand([
            ("B", box(top: 2264, height: 30, x: 0.3, width: 0.2, in: secondBand)),
            ("A", box(top: 2266, height: 30, x: 0.1, width: 0.2, in: secondBand)),
        ], band: secondBand, imageHeight: imageHeight, into: &oneToTwo)
        #expect(TextRecognizer.assemble(oneToTwo.map(\.fragment)) == "AB")

        // Reverse: band 0 reads Left (106) and Right (104); band 1 merges them at edgeDistance 105.
        var twoToOne: [TextRecognizer.BandFragment] = []
        TextRecognizer.mergeBand([
            ("Left", box(top: 2264, height: 30, x: 0.1, width: 0.2, in: firstBand)),
            ("Right", box(top: 2266, height: 30, x: 0.3, width: 0.2, in: firstBand)),
        ], band: firstBand, imageHeight: imageHeight, into: &twoToOne)
        TextRecognizer.mergeBand([
            ("Left Right", box(top: 2265, height: 30, x: 0.1, width: 0.4, in: secondBand)),
        ], band: secondBand, imageHeight: imageHeight, into: &twoToOne)
        #expect(TextRecognizer.assemble(twoToOne.map(\.fragment)) == "Left Right")
    }

    @Test func bridgeBandCentersOnSyntheticCutWithinImageBounds() {
        #expect(TextRecognizer.bridgeBand(centeredAt: 2400, imageHeight: 4560) == 1200..<3600)
        #expect(TextRecognizer.bridgeBand(centeredAt: 2400, imageHeight: 2880) == 480..<2880)
        #expect(TextRecognizer.bridgeBand(centeredAt: 600, imageHeight: 4560) == 0..<2400)
    }
}
