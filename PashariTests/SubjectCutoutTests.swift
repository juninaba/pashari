import AppKit
import Carbon.HIToolbox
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
    @Test func aThinPartInAnotherColourKeepsItsExactColour() throws {
        let body = CGPath(rect: CGRect(x: 20, y: 20, width: 100, height: 160), transform: nil)
        let strap = CGPath(rect: CGRect(x: 120, y: 98, width: 90, height: 2), transform: nil)
        let image = draw([(body, Self.orange), (strap, Self.brown)], on: Self.black)
        let result = pixels(of: try CutoutEdge.cut(image, along: mask(of: [body, strap])))

        let start = 100 * 240 + 120
        #expect(result[start..<start + 90] == pixels(of: image)[start..<start + 90])
    }

    @Test func aSeeThroughScreenshotKeepsItsTransparency() throws {
        let disc = CGPath(ellipseIn: CGRect(x: 60, y: 40, width: 120, height: 120), transform: nil)
        let image = draw([(disc, Self.red.copy(alpha: 0.5)!)], on: Self.green.copy(alpha: 0)!)
        let result = pixels(of: try CutoutEdge.cut(image, along: mask(of: [disc])))

        #expect(result[100 * 240 + 120] == pixels(of: image)[100 * 240 + 120])
        #expect(result[0] == .zero)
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

@MainActor
struct SubjectReviewTests {
    /// The left half of the picture, a wide gap, and a small box on the right.
    private let outlines = [
        CGPath(rect: CGRect(x: 0, y: 0, width: 0.5, height: 1), transform: nil),
        CGPath(rect: CGRect(x: 0.75, y: 0.5, width: 0.25, height: 0.5), transform: nil),
    ]

    /// 200 by 100 points, cropped to 100 by 50 at (40, 20).
    private func makeEditor(
        playCutoutSound: @escaping @MainActor () -> Void = {}
    ) -> AnnotationEditorWindowController {
        let screenshot = Screenshot(
            image: TestImages.make(width: 200, height: 100), scale: 1, capturedAt: Date()
        )
        let editor = AnnotationEditorWindowController(
            model: EditorModel(screenshot: screenshot), playCutoutSound: playCutoutSound
        )
        editor.model.add(.rectangle(CGRect(x: 50, y: 30, width: 20, height: 10)))
        editor.model.crop(to: CGRect(x: 40, y: 20, width: 100, height: 50))
        return editor
    }

    private func find(cut: @escaping @Sendable (Set<Int>) async throws -> CGImage) -> (CGImage) async throws -> FoundSubjects {
        { [outlines] _ in FoundSubjects(outlines: outlines, cut: cut) }
    }

    @Test func severalSubjectsWaitForAChoiceAndOnlyThePickedOnesAreKept() async throws {
        var sounds = 0
        let editor = makeEditor(playCutoutSound: { sounds += 1 })
        let model = editor.model
        model.tool = .redact
        model.add(.redaction(CGRect(x: 100, y: 50, width: 20, height: 10)))
        let before = model.document
        let search = try #require(editor.removeBackground(using: find { indices in
            #expect(indices == [1])
            return await TestImages.make(width: 100, height: 50, background: .init(red: 0, green: 0, blue: 0, alpha: 0))
        }))
        await search.value

        #expect(model.subjectReview?.selected == [0, 1])
        #expect(!model.isBusy && !model.screenshot.isCutout && sounds == 0)
        #expect(editor.window.firstResponder === editor.canvas)
        // Nothing else may start or change until the choice is made.
        #expect(model.redactionSource != nil)
        #expect(model.startSmartRedaction() == nil)
        #expect(editor.removeBackground() == nil)
        model.undo()
        #expect(model.document == before)

        click(CGPoint(x: 20, y: 20), in: editor)
        #expect(model.subjectReview?.selected == [1])
        let cut = try #require(editor.keepSelectedSubjects())
        #expect(model.isRemovingBackground && model.subjectReview == nil)
        await cut.value

        #expect(model.screenshot.isCutout && sounds == 1)
        #expect(model.screenshot.pointSize == CGSize(width: 100, height: 50))
        #expect(model.document.annotations.map(\.shape) == [
            .rectangle(CGRect(x: 10, y: 10, width: 20, height: 10)),
            .redaction(CGRect(x: 60, y: 30, width: 20, height: 10)),
        ])
        model.undo()
        #expect(model.document == before && !model.screenshot.isCutout)
    }

    @Test func theKeyboardChoosesTooAndNothingIsCutWithoutASubject() async throws {
        let editor = makeEditor()
        let model = editor.model
        await editor.removeBackground(using: find { _ in throw CaptureError.noSubject })?.value

        press(kVK_Space, in: editor)
        #expect(model.subjectReview?.selected == [1])
        press(kVK_RightArrow, in: editor)
        press(kVK_Space, in: editor)
        #expect(model.subjectReview?.selected.isEmpty == true)
        press(kVK_Return, in: editor)
        #expect(model.subjectReview != nil && !model.isBusy)
        press(kVK_Escape, in: editor)
        #expect(model.subjectReview == nil && model.canEdit && !model.screenshot.isCutout)
    }

    @Test func closingWhileChoosingReturnsThePictureWithItsBackground() async throws {
        let editor = makeEditor()
        var returned: Screenshot?
        editor.onClose = { returned = $0 }
        await editor.removeBackground(using: find { _ in throw CaptureError.noSubject })?.value
        #expect(editor.model.subjectReview != nil)
        editor.window.close()

        #expect(returned?.isCutout == false)
        #expect(returned?.pointSize == CGSize(width: 100, height: 50))
    }

    @Test func aClickInAGapPicksTheSubjectAroundItButNotOverAnother() {
        let ring = CGMutablePath()
        ring.addRect(CGRect(x: 0, y: 0, width: 1, height: 1))
        ring.move(to: CGPoint(x: 0.1, y: 0.1))
        ring.addLines(between: [(0.1, 0.1), (0.1, 0.9), (0.9, 0.9), (0.9, 0.1)].map { CGPoint(x: $0.0, y: $0.1) })
        ring.closeSubpath()
        let inside = CGPath(rect: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), transform: nil)
        let review = SubjectReview(
            subjects: FoundSubjects(outlines: [ring, inside]) { _ in throw CaptureError.noSubject },
            area: CGRect(x: 100, y: 0, width: 100, height: 100)
        )

        #expect(review.index(at: CGPoint(x: 120, y: 50)) == 0)
        #expect(review.index(at: CGPoint(x: 150, y: 50)) == 1)
        #expect(review.index(at: CGPoint(x: 50, y: 50)) == nil)
    }

    private func click(_ point: CGPoint, in editor: AnnotationEditorWindowController) {
        editor.canvas.mouseDown(with: NSEvent.mouseEvent(
            with: .leftMouseDown, location: editor.canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: editor.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!)
    }

    private func press(_ keyCode: Int, in editor: AnnotationEditorWindowController) {
        editor.canvas.keyDown(with: NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: editor.window.windowNumber,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(keyCode)
        )!)
    }
}
