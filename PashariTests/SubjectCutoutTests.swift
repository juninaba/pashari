import CoreGraphics
import CoreVideo
@testable import Pashari
import Testing

struct CutoutEdgeTests {
    private static let green = CGColor(colorSpace: displayP3, components: [0.1, 0.85, 0.3, 1])!
    private static let black = CGColor(colorSpace: displayP3, components: [0, 0, 0, 1])!
    private static let red = CGColor(colorSpace: displayP3, components: [1, 0.1, 0.05, 1])!
    private static let brown = CGColor(colorSpace: displayP3, components: [0.25, 0.08, 0.02, 1])!
    private static let orange = CGColor(colorSpace: displayP3, components: [0.9, 0.6, 0.2, 1])!
    private static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!

    @Test func theOldBackgroundLeavesTheEdgeAndTheInsideKeepsItsExactColour() throws {
        let disc = CGPath(ellipseIn: CGRect(x: 60, y: 40, width: 120, height: 120), transform: nil)
        let image = draw([(disc, Self.red)], on: Self.green)
        let result = try CutoutEdge.cut(image, along: mask(of: [disc]))

        #expect(result.width == 240 && result.height == 200)
        #expect(result.colorSpace?.name == CGColorSpace.displayP3)
        let before = pixels(of: image), after = pixels(of: result)
        #expect(after[100 * 240 + 120] == before[100 * 240 + 120])
        #expect(after[0] == .zero)
        // The red is 26 of 255 green all over. More would be the background.
        let greenest = after.filter { $0.w > 25 }.map { Int($0.y) * 255 / Int($0.w) }.max()
        #expect(try #require(greenest) < 60)
        #expect(after.contains { $0.w > 25 && $0.w < 230 }, "The edge stays soft")
    }

    /// The thin part is all edge. Seen from the large orange part, brown on
    /// black looks like orange that is mostly transparent.
    @Test func aThinPartInAnotherColourStaysSolid() throws {
        let body = CGPath(rect: CGRect(x: 20, y: 20, width: 100, height: 160), transform: nil)
        let strap = CGPath(rect: CGRect(x: 120, y: 98, width: 90, height: 2), transform: nil)
        let image = draw([(body, Self.orange), (strap, Self.brown)], on: Self.black)
        let result = pixels(of: try CutoutEdge.cut(image, along: mask(of: [body, strap])))

        let middle = result[100 * 240 + 160]
        #expect(middle.w > 220)
        #expect(abs(Int(middle.x) - 64) < 20)
    }

    @Test func aSeeThroughScreenshotKeepsItsTransparency() throws {
        let disc = CGPath(ellipseIn: CGRect(x: 60, y: 40, width: 120, height: 120), transform: nil)
        let image = draw([(disc, Self.red.copy(alpha: 0.5)!)], on: Self.green.copy(alpha: 0)!)
        let result = pixels(of: try CutoutEdge.cut(image, along: mask(of: [disc])))

        #expect(result[100 * 240 + 120] == pixels(of: image)[100 * 240 + 120])
        #expect(result[0] == .zero)
    }

    @Test func aMaskOfAnotherSizeIsRefused() {
        let image = TestImages.make(width: 10, height: 10)
        #expect(throws: CaptureError.self) { try CutoutEdge.cut(image, along: mask(of: [])) }
    }

    private func draw(_ shapes: [(CGPath, CGColor)], on background: CGColor) -> CGImage {
        let context = makeContext()
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: 240, height: 200))
        for (path, color) in shapes {
            context.setFillColor(color)
            context.addPath(path)
            context.fillPath()
        }
        return context.makeImage()!
    }

    /// Soft-edged like Vision's masks, and a little wider than the shapes.
    private func mask(of paths: [CGPath]) -> CVPixelBuffer {
        let context = makeContext()
        for width in stride(from: 5.0, through: 0, by: -1) {
            context.setBlendMode(.copy)
            context.setFillColor(gray: 1, alpha: 1 - width / 6)
            context.setStrokeColor(gray: 1, alpha: 1 - width / 6)
            context.setLineWidth(width)
            for path in paths {
                context.addPath(path)
                context.drawPath(using: width > 0 ? .fillStroke : .fill)
            }
        }
        let shares = pixels(of: context.makeImage()!)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 240, 200, kCVPixelFormatType_OneComponent32Float, nil, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer!, []) }
        for y in 0..<200 {
            let row = CVPixelBufferGetBaseAddress(buffer!)!.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer!))
                .assumingMemoryBound(to: Float.self)
            for x in 0..<240 { row[x] = Float(shares[y * 240 + x].w) / 255 }
        }
        return buffer!
    }

    private func pixels(of image: CGImage) -> [SIMD4<UInt8>] {
        let context = makeContext()
        context.draw(image, in: CGRect(x: 0, y: 0, width: 240, height: 200))
        let data = context.data!.assumingMemoryBound(to: SIMD4<UInt8>.self)
        return Array(UnsafeBufferPointer(start: data, count: 240 * 200))
    }

    private func makeContext() -> CGContext {
        CGContext(
            data: nil, width: 240, height: 200, bitsPerComponent: 8, bytesPerRow: 240 * 4,
            space: Self.displayP3, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }
}
