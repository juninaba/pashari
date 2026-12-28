import AppKit
import Carbon.HIToolbox
import Testing

@testable import Pashari

extension TestImages.RGBA {
    var isSeeThroughBlue: Bool {
        red == 0 && green == 0 && (64...192).contains(blue) && alpha == 255
    }
}

@MainActor
struct SeeThroughRedactionTests {
    private let inside = CGPoint(x: 35, y: 25)
    private let other = CGPoint(x: 85, y: 50)

    private func harness(_ tool: EditorTool) -> CanvasHarness {
        let harness = CanvasHarness()
        harness.model.add(.redaction(CGRect(x: 80, y: 45, width: 15, height: 10)))
        harness.model.add(.redaction(CGRect(x: 10, y: 10, width: 40, height: 30)))
        harness.model.tool = tool
        return harness
    }

    private func exportedPixel(_ harness: CanvasHarness, at point: CGPoint) throws -> TestImages.RGBA {
        let output = try harness.model.flattened()
        return TestImages.pixel(of: output.image, x: Int(point.x * output.scale), y: Int(point.y * output.scale))
    }

    @Test func aRedactionIsSeeThroughOnlyWhileItIsDrawn() throws {
        let harness = CanvasHarness()
        harness.model.add(.redaction(CGRect(x: 80, y: 45, width: 15, height: 10)))
        harness.model.tool = .redact

        harness.mouseDown(at: CGPoint(x: 10, y: 10))
        harness.mouseDragged(to: CGPoint(x: 50, y: 40))
        #expect(harness.renderedPixel(at: inside).isSeeThroughBlue)
        #expect(harness.renderedPixel(at: other) == .black)

        harness.mouseUp(at: CGPoint(x: 50, y: 40))
        #expect(harness.renderedPixel(at: CGPoint(x: 15, y: 15)) == .black)
        #expect(try exportedPixel(harness, at: inside) == .black)
    }

    @Test(arguments: [CGPoint(x: 20, y: 20), CGPoint(x: 50, y: 40)])
    func aRedactionIsSeeThroughOnlyWhileItIsMovedOrResized(start: CGPoint) throws {
        let harness = harness(.select)
        #expect(harness.model.select(at: inside))

        harness.mouseDown(at: start)
        #expect(harness.renderedPixel(at: inside) == .black)
        for offset: CGFloat in [6, 0] {
            harness.mouseDragged(to: CGPoint(x: start.x + offset, y: start.y + offset))
            #expect(harness.renderedPixel(at: inside).isSeeThroughBlue)
            #expect(harness.renderedPixel(at: other) == .black)
            #expect(try exportedPixel(harness, at: inside) == .black)
        }

        harness.mouseUp(at: start)
        #expect(harness.renderedPixel(at: inside) == .black)
    }

    @Test(arguments: [CGPoint(x: 20, y: 20), CGPoint(x: 50, y: 40)])
    func escapeTurnsTheRedactionBlackAgain(start: CGPoint) {
        let harness = harness(.select)
        #expect(harness.model.select(at: inside))

        harness.mouseDown(at: start)
        harness.mouseDragged(to: CGPoint(x: start.x + 6, y: start.y + 6))
        harness.press(keyCode: kVK_Escape)

        #expect(harness.renderedPixel(at: inside) == .black)
    }

    @Test(arguments: [false, true])
    func exportingInTheMiddleOfADragKeepsTheRedactionBlack(moving: Bool) throws {
        let harness = harness(moving ? .select : .redact)
        harness.model.deselect()

        harness.mouseDown(at: CGPoint(x: 12, y: 12))
        harness.mouseDragged(to: CGPoint(x: 60, y: 42))
        harness.canvas.finishEditing()

        let added = moving ? CGPoint(x: 70, y: 50) : CGPoint(x: 57, y: 30)
        #expect(harness.renderedPixel(at: added) == .black)
        #expect(try exportedPixel(harness, at: added) == .black)
    }

    @Test(arguments: [false, true])
    func aBlurDrawnLaterLeavesNoHoleInASeeThroughRedaction(isCutout: Bool) {
        let harness = harness(.select)
        harness.model.add(.blur(CGRect(x: 5, y: 5, width: 50, height: 40)))
        if isCutout { harness.model.applyCutout(TestImages.make(width: 200, height: 120)) }
        #expect(harness.renderedPixel(at: inside) == .black)

        harness.mouseDown(at: CGPoint(x: 20, y: 20))
        harness.mouseDragged(to: CGPoint(x: 22, y: 20))

        #expect(harness.renderedPixel(at: inside).isSeeThroughBlue)
    }
}
