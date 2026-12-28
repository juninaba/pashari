import CoreGraphics
import Foundation
import Testing

@testable import Pashari

@MainActor
struct BlurPatchTests {
    /// Black bars on white, as far apart as the stems of a letter that
    /// fills `text`.
    private func stems(in text: CGRect, scale: CGFloat, cornerRadius: CGFloat = 0, opacity: CGFloat = 1) -> Screenshot {
        let context = CGContext(
            data: nil, width: Int(400 * scale), height: Int(240 * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.scaleBy(x: scale, y: scale)
        let window = CGRect(x: 0, y: 0, width: 400, height: 240)
        context.addPath(CGPath(roundedRect: window, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        context.clip()
        context.setFillColor(CGColor(gray: 1, alpha: opacity))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 240))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        let pitch = text.height / 2
        for x in stride(from: text.minX, to: text.maxX, by: pitch) {
            context.fill(CGRect(x: x, y: 240 - text.maxY, width: pitch / 2, height: text.height))
        }
        return Screenshot(image: context.makeImage()!, scale: scale, capturedAt: Date())
    }

    /// How far the stems still stand out from the gaps on both sides.
    private func contrast(of screenshot: Screenshot, blurring rects: [CGRect], over text: CGRect) throws -> Int {
        let model = EditorModel(screenshot: screenshot)
        rects.forEach { model.add(.blur($0)) }
        let pixel = try TestImages.pixelReader(for: model.flattened().image)
        let step = text.height / 4
        func level(_ x: CGFloat) -> Int {
            Int(pixel(Int(x * screenshot.scale), Int((text.midY + 5) * screenshot.scale)).red)
        }
        return stride(from: text.minX + step * 2.5, to: text.maxX - step * 2, by: step * 2)
            .map { abs(level($0 - step) + level($0 + step) - 2 * level($0)) / 2 }
            .max()!
    }

    @Test(arguments: [40, 80, 160] as [CGFloat], [1, 2] as [CGFloat])
    func aBlurGrowsWithTheTextItCovers(height: CGFloat, scale: CGFloat) throws {
        let text = CGRect(x: 0, y: 40, width: 400, height: height)
        let screenshot = stems(in: text, scale: scale)

        #expect(try contrast(of: screenshot, blurring: [text], over: text) < 5)
    }

    @Test(arguments: [1, 0.5] as [CGFloat])
    func theOriginalDoesNotShowThroughTheBlurOfAWindow(opacity: CGFloat) throws {
        let text = CGRect(x: 0, y: 0, width: 400, height: 240)
        let screenshot = stems(in: text, scale: 1, cornerRadius: 26, opacity: opacity)

        #expect(try contrast(of: screenshot, blurring: [text], over: text) < 5)
    }

    @Test func aMarkUnderABlurDoesNotShowThroughInATranslucentWindow() throws {
        let screenshot = stems(in: CGRect(x: 0, y: 0, width: 400, height: 20), scale: 1, opacity: 0.25)
        let model = EditorModel(screenshot: screenshot)
        model.add(.line(from: CGPoint(x: 50, y: 150), to: CGPoint(x: 350, y: 150)))
        model.add(.blur(CGRect(x: 40, y: 100, width: 320, height: 100)))
        let pixel = try TestImages.pixelReader(for: model.flattened().image)

        #expect(pixel(200, 150) == pixel(200, 120))
        #expect(pixel(200, 120).alpha == 255)
    }

    @Test(arguments: [0, 4] as [CGFloat])
    func stripsOverOneHeadingBlurItAsAWhole(gap: CGFloat) throws {
        let text = CGRect(x: 0, y: 40, width: 400, height: 120)
        let screenshot = stems(in: text, scale: 1)
        let strips = (0..<6).map { CGRect(x: 0, y: 40 + CGFloat($0) * 20, width: 400, height: 20 - gap) }

        #expect(try contrast(of: screenshot, blurring: strips, over: text) < 5)
    }

    @Test func aBlurThatJoinsTwoOthersMakesThemOne() {
        let rects = [
            CGRect(x: 0, y: 0, width: 50, height: 20), CGRect(x: 0, y: 60, width: 50, height: 20),
            CGRect(x: 200, y: 0, width: 50, height: 20), CGRect(x: 0, y: 20, width: 50, height: 40),
        ]
        let marks = rects.map { Annotation(shape: .blur($0), color: .red, size: .medium) }

        #expect(BlurPatch.rects(for: Array(marks.prefix(3))) == Array(rects.prefix(3)))
        #expect(BlurPatch.rects(for: marks) == [rects[2], CGRect(x: 0, y: 0, width: 50, height: 80)])
    }

    @Test(arguments: [0, 0.4] as [CGFloat])
    func coloursBesideABlurStayOut(overlap: CGFloat) throws {
        let covered = CGRect(x: 40, y: 20, width: 120, height: 80)
        let image = TestImages.make(width: 200, height: 120, patchRect: covered)
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        model.add(.blur(covered.insetBy(dx: -overlap, dy: -overlap)))

        let pixel = try TestImages.pixelReader(for: model.flattened().image)
        for (x, y) in [(40, 20), (159, 99), (100, 60)] {
            #expect(pixel(x, y) == .red)
        }
    }

    @Test func aBlurMovedOffTheImageDoesNotStopTheExport() throws {
        let image = TestImages.make(width: 200, height: 120)
        let model = EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date()))
        model.add(.blur(CGRect(x: 250, y: 20, width: 40, height: 40)))

        #expect(try TestImages.pixel(of: model.flattened().image, x: 199, y: 40) == .blue)
    }
}
