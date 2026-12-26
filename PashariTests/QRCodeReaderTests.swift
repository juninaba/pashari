import AppKit
import CoreImage
import Testing

@testable import Pashari

@MainActor
struct QRCodeReaderTests {
    @Test(arguments: ["https://example.com/menu?table=12", "WIFI:T:WPA;S:Cafe;P:secret;;", "こんにちは 世界"])
    func readsWhatACodeHolds(contents: String) async throws {
        let code = try makeCode(contents)
        #expect(try await QRCodeReader.read(code) == [contents])
    }

    /// A tight selection leaves out the white margin that the standard asks for.
    @Test func readsACodeWithoutAMargin() async throws {
        let code = try makeCode("https://example.com")
        let margin = Self.moduleSide
        let tight = try #require(code.cropping(to: CGRect(x: 0, y: 0, width: code.width, height: code.height)
            .insetBy(dx: CGFloat(margin), dy: CGFloat(margin))))
        #expect(try await QRCodeReader.read(tight) == ["https://example.com"])
    }

    @Test func readsDifferentCodesInReadingOrder() async throws {
        let image = try makeImage([
            ("top left", CGPoint(x: 40, y: 48)), ("top right", CGPoint(x: 340, y: 40)),
            ("bottom left", CGPoint(x: 40, y: 340)), ("top left", CGPoint(x: 340, y: 340)),
        ])
        #expect(try await QRCodeReader.read(image) == ["top left", "top right", "bottom left"])
    }

    @Test func findsNothingInAnEmptyCodeOrAnImageWithoutOne() async throws {
        let empty = try makeCode("")
        #expect(try await QRCodeReader.read(empty) == [])
        #expect(try await QRCodeReader.read(TestImages.make(width: 200, height: 100)) == [])
    }

    @Test(arguments: ["https://example.com/a?b=c", "http://example.com", "HTTPS://EXAMPLE.COM/A", " https://example.com\n"])
    func offersToOpenAWebAddress(contents: String) {
        let trimmed = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(QRCodeReader.link(in: [contents])?.absoluteString == trimmed)
    }

    @Test(arguments: [
        ["file:///Applications/Calculator.app"], ["tel:0312345678"], ["shortcuts://run-shortcut?name=A"],
        ["example.com"], ["https://"], ["Visit https://example.com"], ["https://apple.com@example.com"],
        ["https://" + String(repeating: "a.", count: 60) + "example.com"],
        ["https://example.com/a", "https://example.com/b"], [],
    ])
    func offersToOpenNothingElse(contents: [String]) {
        #expect(QRCodeReader.link(in: contents) == nil)
    }

    @Test func theMessageShowsTheAddressAndOpensItOnlyOnAClick() throws {
        let link = try #require(URL(string: "https://example.com/" + String(repeating: "long/", count: 100)))
        var opened = 0
        let view = CaptureFeedbackView(message: "Copied", link: link) { opened += 1 }

        let labels = view.subviews.compactMap { $0 as? NSTextField }
        #expect(labels.map(\.stringValue) == ["Copied", link.absoluteString])
        #expect(view.subviews.allSatisfy { view.bounds.contains($0.frame) })
        #expect(view.frame.width < 520 && view.frame.height < 100)
        #expect(opened == 0)

        let button = try #require(view.subviews.compactMap { $0 as? PanelButton }.first)
        button.performClick(nil)
        #expect(opened == 1)
    }

    @Test(arguments: ["https://a.jp", "https://example.com/menu?table=12"])
    func theMessageShowsAShortAddressInFull(address: String) throws {
        let view = CaptureFeedbackView(message: "Copied", link: try #require(URL(string: address))) {}
        let label = try #require(view.subviews.compactMap { $0 as? NSTextField }.last)
        #expect(label.stringValue == address)
        // AppKit has a frame to expand to only when the text is cut off.
        #expect(label.cell?.expansionFrame(withFrame: label.bounds, in: label) == .zero)
    }

    private static let moduleSide = 6

    /// The filter's picture has a margin of one module.
    private func makeCode(_ contents: String) throws -> CGImage {
        let filter = try #require(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data(contents.utf8), forKey: "inputMessage")
        let output = try #require(filter.outputImage)
            .samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: CGFloat(Self.moduleSide), y: CGFloat(Self.moduleSide)))
        return try #require(CIContext().createCGImage(output, from: output.extent))
    }

    /// `origin` is the top left corner of a code, counted from the top left.
    private func makeImage(_ codes: [(contents: String, origin: CGPoint)]) throws -> CGImage {
        let side = 600
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        for (contents, origin) in codes {
            let code = try makeCode(contents)
            context.draw(code, in: CGRect(
                x: origin.x, y: CGFloat(side - code.height) - origin.y,
                width: CGFloat(code.width), height: CGFloat(code.height)
            ))
        }
        return try #require(context.makeImage())
    }
}
