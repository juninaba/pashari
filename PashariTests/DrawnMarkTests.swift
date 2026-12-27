import AppKit
import Carbon.HIToolbox
import Testing

@testable import Pashari

/// The mark just drawn can be corrected while its tool is still chosen, but
/// never gets in the way of drawing the next one.
@MainActor
struct DrawnMarkTests {
    /// Drawn from (20, 30) to (70, 30), so its grips are at (2, 30), (45, 30)
    /// and (88, 30).
    private let arrow = Annotation.Shape.arrow(from: CGPoint(x: 20, y: 30), to: CGPoint(x: 70, y: 30))

    private func harness(_ tool: EditorTool) -> CanvasHarness {
        let harness = CanvasHarness()  // 100 x 60 points
        harness.model.tool = tool
        return harness
    }

    private func drawnArrow() -> CanvasHarness {
        let harness = harness(.arrow)
        harness.drag(from: CGPoint(x: 20, y: 30), to: CGPoint(x: 70, y: 30))
        return harness
    }

    // MARK: - Correcting

    @Test(arguments: [EditorTool.arrow, .line, .rectangle, .ellipse, .pen, .blur, .redact])
    func aDrawnMarkStaysSelectedAndTheToolStaysChosen(tool: EditorTool) {
        let harness = harness(tool)

        harness.drag(from: CGPoint(x: 20, y: 15), to: CGPoint(x: 70, y: 45))

        #expect(harness.model.selectedID == harness.model.document.annotations.last?.id)
        #expect(harness.model.selectedID != nil)
        #expect(harness.model.tool == tool)
        harness.press(keyCode: kVK_Delete)
        #expect(harness.shapes.isEmpty)
        harness.model.undo()
        #expect(harness.shapes.count == 1)
    }

    @Test func theMiddleGripMovesTheMarkInOneUndoStep() {
        let harness = drawnArrow()

        harness.stroke(through: [CGPoint(x: 45, y: 30), CGPoint(x: 46, y: 33), CGPoint(x: 50, y: 40)])

        #expect(harness.shapes == [.arrow(from: CGPoint(x: 25, y: 40), to: CGPoint(x: 75, y: 40))])
        #expect(harness.model.tool == .arrow)
        #expect(harness.model.selectedID != nil)
        harness.model.undo()
        #expect(harness.shapes == [arrow])
    }

    @Test func theOuterGripsMoveOneEndWithoutAJump() {
        let harness = drawnArrow()

        harness.drag(from: CGPoint(x: 88, y: 30), to: CGPoint(x: 86, y: 42))
        #expect(harness.shapes == [.arrow(from: CGPoint(x: 20, y: 30), to: CGPoint(x: 68, y: 42))])
        harness.model.undo()
        #expect(harness.shapes == [arrow])

        harness.drag(from: CGPoint(x: 2, y: 30), to: CGPoint(x: 12, y: 20))
        #expect(harness.shapes == [.arrow(from: CGPoint(x: 30, y: 20), to: CGPoint(x: 70, y: 30))])
    }

    @Test(arguments: [EditorTool.rectangle, .ellipse, .blur, .redact])
    func boxesHaveAGripInTheMiddleAndOutsideTwoCorners(tool: EditorTool) {
        let harness = harness(tool)
        harness.drag(from: CGPoint(x: 20, y: 18), to: CGPoint(x: 70, y: 42))
        let corner = 18 / 2.0.squareRoot()

        harness.drag(from: CGPoint(x: 45, y: 30), to: CGPoint(x: 50, y: 26))
        #expect(harness.model.selectedAnnotation?.bounds.midX == 50)
        #expect(harness.model.selectedAnnotation?.bounds.midY == 26)
        harness.model.undo()

        harness.drag(from: CGPoint(x: 70 + corner, y: 42 + corner), to: CGPoint(x: 60 + corner, y: 40 + corner))
        let expected = tool.shape(from: CGPoint(x: 20, y: 18), to: CGPoint(x: 60, y: 40))
        #expect(harness.shapes.count == 1)
        guard let bounds = harness.model.selectedAnnotation?.bounds, let expected else {
            Issue.record("The box should still be there")
            return
        }
        let wanted = Annotation(shape: expected, color: .red, size: .medium).bounds
        #expect(abs(bounds.maxX - wanted.maxX) < 0.01 && abs(bounds.maxY - wanted.maxY) < 0.01)
        #expect(abs(bounds.minX - wanted.minX) < 0.01 && abs(bounds.minY - wanted.minY) < 0.01)
    }

    /// The grips keep their distance and their reach on screen.
    @Test(arguments: [0.25, 1, 4])
    func theGripsFollowTheZoom(zoom: CGFloat) {
        let visible = CGRect(x: 0, y: 0, width: 4000, height: 4000)
        let mark = Annotation(
            shape: .line(from: CGPoint(x: 1000, y: 1000), to: CGPoint(x: 1000, y: 1400)), color: .red, size: .medium
        )
        func grip(pastTheEnd distance: CGFloat) -> MarkGrip? {
            mark.grip(at: CGPoint(x: 1000, y: 1400 + distance / zoom), magnification: zoom, within: visible)
        }

        #expect(grip(pastTheEnd: 0) == nil)
        #expect(grip(pastTheEnd: 10) == nil)
        #expect(grip(pastTheEnd: 18) == .resize(.end))
        #expect(grip(pastTheEnd: 26) == nil)
        #expect(mark.grip(at: CGPoint(x: 1000, y: 1200), magnification: zoom, within: visible) == .move)
    }

    @Test func gripsWithoutRoomAreLeftOut() {
        let visible = CGRect(x: 0, y: 0, width: 100, height: 60)
        func grips(from: CGPoint, to: CGPoint) -> [MarkGrip] {
            Annotation(shape: .arrow(from: from, to: to), color: .red, size: .medium).grips(within: visible).map(\.grip)
        }

        // Its tip is at the edge of the picture.
        #expect(grips(from: CGPoint(x: 30, y: 30), to: CGPoint(x: 95, y: 30)) == [.resize(.start), .move])
        // Too short for a grip in the middle.
        #expect(grips(from: CGPoint(x: 40, y: 30), to: CGPoint(x: 60, y: 30)) == [.resize(.start), .resize(.end)])
    }

    @Test func escapeDuringACorrectionPutsTheMarkBack() {
        let harness = drawnArrow()

        harness.mouseDown(at: CGPoint(x: 45, y: 30))
        harness.mouseDragged(to: CGPoint(x: 50, y: 45))
        harness.press(keyCode: kVK_Escape)
        harness.mouseUp(at: CGPoint(x: 50, y: 45))

        #expect(harness.shapes == [arrow])
        #expect(harness.model.selectedID != nil)
    }

    // MARK: - Drawing on

    @Test(arguments: [
        CGPoint(x: 70, y: 30),  // on the tip, to go on from there
        CGPoint(x: 74, y: 33),  // just past it
        CGPoint(x: 20, y: 30),  // from the same start
        CGPoint(x: 16, y: 28),
        CGPoint(x: 32, y: 30),  // on the shaft
        CGPoint(x: 58, y: 31),
        CGPoint(x: 52, y: 30),  // right beside the grip in its middle
        CGPoint(x: 45, y: 38),
    ])
    func anArrowStartedOnOrNearTheLastOneIsANewArrow(start: CGPoint) {
        let harness = drawnArrow()
        let end = CGPoint(x: 50, y: 55)

        harness.drag(from: start, to: end)

        #expect(harness.shapes == [arrow, .arrow(from: start, to: end)])
    }

    /// Lines of text blacked out one after the other, from their left edges.
    @Test(arguments: [EditorTool.redact, .blur, .rectangle])
    func boxesInACloselySpacedListAreAllDrawn(tool: EditorTool) {
        let harness = harness(tool)
        let rows: [(CGPoint, CGPoint)] = [
            (CGPoint(x: 20, y: 4), CGPoint(x: 80, y: 18)),
            (CGPoint(x: 17, y: 20), CGPoint(x: 60, y: 34)),
            (CGPoint(x: 23, y: 33), CGPoint(x: 90, y: 50)),
        ]

        for (start, end) in rows { harness.drag(from: start, to: end) }

        #expect(harness.shapes == rows.map { tool.shape(from: $0.0, to: $0.1)! })
    }

    /// The strokes of a letter cross and touch, also in their middle.
    @Test func thePenNeverPicksUpTheLastStroke() {
        let harness = harness(.pen)
        let strokes = [
            [CGPoint(x: 20, y: 30), CGPoint(x: 45, y: 30), CGPoint(x: 70, y: 30)],
            [CGPoint(x: 45, y: 30), CGPoint(x: 45, y: 50)],
            [CGPoint(x: 45, y: 50), CGPoint(x: 70, y: 30)],
            [CGPoint(x: 72, y: 31), CGPoint(x: 80, y: 40)],
        ]

        for stroke in strokes { harness.stroke(through: stroke) }

        #expect(harness.shapes == strokes.map { .pen($0) })
    }

    /// A frame blinking around every stroke would be in the way of writing.
    @Test func theFrameAroundAPenStrokeWaitsForAPause() async throws {
        let harness = harness(.pen)
        harness.stroke(through: [CGPoint(x: 20, y: 20), CGPoint(x: 70, y: 40)])

        // On the frame's left edge, 6 points from the first point.
        let edge = (0..<20).map { CGPoint(x: 14, y: 16 + CGFloat($0)) }
        #expect(edge.allSatisfy { harness.renderedPixel(at: $0) == .blue })

        try await Task.sleep(for: AnnotationCanvasView.penFrameDelay + .milliseconds(300))
        #expect(edge.contains { harness.renderedPixel(at: $0) != .blue })
    }

    @Test func numbersCanBePlacedCloseTogether() {
        let harness = harness(.counter)

        // Beside each other, overlapping, and by a click right on top.
        let centers = [CGPoint(x: 20, y: 20), CGPoint(x: 36, y: 20), CGPoint(x: 44, y: 26), CGPoint(x: 44, y: 26)]
        for center in centers { harness.click(at: center) }

        #expect(harness.shapes == centers.enumerated().map { .counter($0.offset + 1, center: $0.element) })
    }

    @Test func aClickThatSlipsALittleStillPlacesANumber() {
        let harness = harness(.counter)
        harness.click(at: CGPoint(x: 20, y: 20))

        harness.drag(from: CGPoint(x: 25, y: 20), to: CGPoint(x: 26, y: 21))

        #expect(harness.shapes == [.counter(1, center: CGPoint(x: 20, y: 20)), .counter(2, center: CGPoint(x: 25, y: 20))])
    }

    @Test func draggingTheLastNumberMovesIt() {
        let harness = harness(.counter)
        harness.click(at: CGPoint(x: 20, y: 20))

        harness.drag(from: CGPoint(x: 25, y: 20), to: CGPoint(x: 45, y: 30))

        #expect(harness.shapes == [.counter(1, center: CGPoint(x: 40, y: 30))])
        harness.model.undo()
        #expect(harness.shapes == [.counter(1, center: CGPoint(x: 20, y: 20))])
    }

    /// The mark cannot follow the pointer past the edge, but it was a drag.
    @Test func draggingANumberAgainstTheEdgePlacesNoOther() {
        let harness = harness(.counter)
        harness.click(at: CGPoint(x: 1, y: 20))

        harness.drag(from: CGPoint(x: 1, y: 20), to: CGPoint(x: -9, y: 20))

        #expect(harness.shapes == [.counter(1, center: CGPoint(x: 0, y: 20))])
    }

    @Test func draggingTheLastTextMovesItAndAClickStillStartsANewOne() throws {
        let harness = harness(.text)
        harness.click(at: CGPoint(x: 20, y: 15))
        harness.type("Hello")
        harness.canvas.finishEditing()

        harness.drag(from: CGPoint(x: 30, y: 25), to: CGPoint(x: 40, y: 35))
        #expect(harness.shapes == [.text("Hello", origin: CGPoint(x: 30, y: 25))])
        #expect(harness.textView == nil)

        harness.click(at: CGPoint(x: 40, y: 35))
        #expect(harness.textView?.string == "")
        harness.type("new")
        harness.canvas.finishEditing()
        #expect(harness.shapes.last == .text("new", origin: CGPoint(x: 40, y: 35)))
    }

    @Test func copyingInTheMiddleOfAPressPlacesNothing() {
        let harness = harness(.counter)
        harness.click(at: CGPoint(x: 20, y: 20))

        harness.mouseDown(at: CGPoint(x: 20, y: 20))
        harness.canvas.finishEditing()
        harness.mouseUp(at: CGPoint(x: 20, y: 20))

        #expect(harness.shapes.count == 1)
    }

    @Test func aClickBesideTheMarkLetsGoOfIt() {
        let harness = drawnArrow()

        harness.click(at: CGPoint(x: 50, y: 50))

        #expect(harness.shapes == [arrow])
        #expect(harness.model.selectedID == nil)
    }

    @Test func textKeptByChoosingAnotherToolIsNotSelected() {
        let harness = harness(.text)
        harness.click(at: CGPoint(x: 20, y: 15))
        harness.type("kept")

        harness.model.tool = .arrow

        #expect(harness.shapes.count == 1)
        #expect(harness.model.selectedID == nil)
    }

    // MARK: - Colour and size

    @Test func aColourPickedWhileDrawingIsForTheNextMark() {
        let harness = drawnArrow()

        harness.model.chooseColor(.blue)
        harness.model.chooseSize(.large)

        #expect(harness.model.displayedColor == .blue)
        #expect(harness.model.displayedSize == .large)
        #expect(harness.model.document.annotations.map(\.color) == [.red])
        #expect(harness.model.document.annotations.map(\.size) == [.medium])
        harness.drag(from: CGPoint(x: 10, y: 50), to: CGPoint(x: 80, y: 55))
        #expect(harness.model.document.annotations.map(\.color) == [.red, .blue])
        #expect(harness.model.document.annotations.map(\.size) == [.medium, .large])
    }

    @Test func aColourPickedWithSelectIsForTheMarkJustDrawn() {
        let harness = drawnArrow()

        harness.model.tool = .select
        #expect(harness.model.selectedID != nil)
        harness.model.chooseColor(.blue)

        #expect(harness.model.document.annotations.map(\.color) == [.blue])
    }

    @Test(arguments: [EditorTool.blur, .redact])
    func theColourOfTheNextMarkCanBePickedAfterABoxWithoutOne(tool: EditorTool) {
        let harness = harness(tool)
        harness.drag(from: CGPoint(x: 20, y: 15), to: CGPoint(x: 70, y: 45))

        #expect(harness.model.canEditStyle)
        harness.model.chooseColor(.green)

        #expect(harness.model.color == .green)
    }

    // MARK: - Find Same Text

    @Test func theLastBlackBoxIsWhatFindSameTextLooksFor() {
        let harness = harness(.redact)
        harness.drag(from: CGPoint(x: 10, y: 5), to: CGPoint(x: 60, y: 20))
        harness.drag(from: CGPoint(x: 10, y: 30), to: CGPoint(x: 60, y: 45))
        #expect(harness.model.redactionSource == CGRect(x: 10, y: 30, width: 50, height: 15))

        harness.press(keyCode: kVK_Escape)
        #expect(harness.model.selectedID == nil)
        #expect(harness.model.redactionSource == CGRect(x: 10, y: 30, width: 50, height: 15))

        harness.press(keyCode: kVK_Delete)
        harness.model.undo()
        #expect(harness.model.redactionSource == CGRect(x: 10, y: 5, width: 50, height: 15))

        harness.model.tool = .arrow
        #expect(harness.model.redactionSource == nil)
    }

    /// As before: the search goes on from the last box, not from the one
    /// that was searched for.
    @Test func theLastFoundBoxIsTheNextSourceUnlessOneWasPickedWithSelect() {
        let drawn = CGRect(x: 10, y: 5, width: 50, height: 15)
        let found = CGRect(x: 10, y: 30, width: 20, height: 15)
        for picksWithSelect in [false, true] {
            let harness = harness(.redact)
            harness.drag(from: CGPoint(x: 10, y: 5), to: CGPoint(x: 60, y: 20))
            if picksWithSelect { harness.model.tool = .select }
            harness.model.redactionReview = RedactionReview(boxes: [found])

            harness.model.applySmartRedaction()

            #expect(harness.model.redactionSource == (picksWithSelect ? drawn : found))
        }
    }

    // MARK: - Output

    /// What Copy, Save, Pin and Close hand on: a mark with dots, and one with
    /// a frame.
    @Test(arguments: [
        Annotation.Shape.arrow(from: CGPoint(x: 20, y: 30), to: CGPoint(x: 70, y: 30)),
        .counter(1, center: CGPoint(x: 50, y: 30)),
    ])
    func theGripsAreOnlyOnScreen(shape: Annotation.Shape) async throws {
        let editor = AnnotationEditorWindowController(model: makeModel())
        let model = editor.model
        model.add(shape, selecting: true)
        #expect(model.selectedID != nil)
        let plain = makeModel()
        plain.add(shape)
        let expected = try await ScreenshotWriter.pngData(for: plain.flattened())

        // Copy and Save write this.
        #expect(try await ScreenshotWriter.pngData(for: model.flattened()) == expected)

        var pinned: Screenshot?
        editor.onPin = { pinned = $0 }
        let task = try #require(editor.pinToScreen())
        await task.value
        #expect(try await ScreenshotWriter.pngData(for: #require(pinned)) == expected)
    }

    @Test func theGripsAreShownOnTheCanvas() {
        let harness = drawnArrow()

        for x in [2, 45, 88] {
            #expect(harness.renderedPixel(at: CGPoint(x: x, y: 30)) != .blue)
        }
        // The ends themselves stay free to be seen, and to draw from.
        #expect(harness.renderedPixel(at: CGPoint(x: 77, y: 30)) == .blue)
        harness.press(keyCode: kVK_Escape)
        #expect(harness.renderedPixel(at: CGPoint(x: 88, y: 30)) == .blue)
    }
}
