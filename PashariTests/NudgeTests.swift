import AppKit
import Carbon.HIToolbox
import Testing

@testable import Pashari

/// Moving the selected mark with the arrow keys.
@MainActor
struct NudgeTests {
    /// A number at (50, 30), still selected.
    private func placedNumber() -> CanvasHarness {
        let harness = CanvasHarness()  // 100 x 60 points
        harness.model.tool = .counter
        harness.click(at: CGPoint(x: 50, y: 30))
        return harness
    }

    private func center(_ harness: CanvasHarness) -> CGPoint? {
        guard case .counter(_, let center) = harness.shapes.first else { return nil }
        return center
    }

    @Test(arguments: [
        (kVK_LeftArrow, CGVector(dx: -1, dy: 0)), (kVK_RightArrow, CGVector(dx: 1, dy: 0)),
        (kVK_UpArrow, CGVector(dx: 0, dy: -1)), (kVK_DownArrow, CGVector(dx: 0, dy: 1)),
    ])
    func anArrowKeyMovesByAPointAndWithShiftByTen(keyCode: Int, direction: CGVector) {
        let harness = placedNumber()

        // Real arrow keys carry these two flags as well.
        harness.press(keyCode: keyCode, modifiers: [.function, .numericPad])
        #expect(center(harness) == CGPoint(x: 50 + direction.dx, y: 30 + direction.dy))

        harness.press(keyCode: keyCode, modifiers: [.function, .numericPad, .shift])
        #expect(center(harness) == CGPoint(x: 50 + direction.dx * 11, y: 30 + direction.dy * 11))
        #expect(harness.model.selectedID != nil)
    }

    @Test func holdingAKeyIsOneUndoStepAndEveryPressOneOfItsOwn() {
        let harness = placedNumber()

        harness.press(keyCode: kVK_RightArrow)
        for _ in 0..<20 { harness.press(keyCode: kVK_RightArrow, isRepeat: true) }
        harness.press(keyCode: kVK_DownArrow)
        #expect(center(harness) == CGPoint(x: 71, y: 31))

        harness.model.undo()
        #expect(center(harness) == CGPoint(x: 71, y: 30))
        harness.model.undo()
        #expect(center(harness) == CGPoint(x: 50, y: 30))
        harness.model.redo()
        #expect(center(harness) == CGPoint(x: 71, y: 30))
        harness.model.undo()
        harness.model.undo()
        #expect(harness.shapes.isEmpty)
    }

    /// The first step after an undo must not overwrite what was there.
    @Test func undoingWhileTheKeyIsHeldStartsANewStep() {
        let harness = placedNumber()
        harness.press(keyCode: kVK_RightArrow)
        harness.press(keyCode: kVK_RightArrow, isRepeat: true)
        harness.model.undo()

        harness.press(keyCode: kVK_RightArrow, isRepeat: true)
        harness.press(keyCode: kVK_RightArrow, isRepeat: true)

        #expect(center(harness) == CGPoint(x: 52, y: 30))
        #expect(!harness.model.canRedo)
        harness.model.undo()
        #expect(center(harness) == CGPoint(x: 50, y: 30))
    }

    @Test func aHeldKeyDoesNotSwallowTheChangeBeforeIt() {
        let harness = placedNumber()
        harness.press(keyCode: kVK_RightArrow)
        harness.model.tool = .select
        harness.model.chooseColor(.blue)

        harness.press(keyCode: kVK_RightArrow, isRepeat: true)

        harness.model.undo()
        #expect(center(harness) == CGPoint(x: 51, y: 30))
        #expect(harness.model.selectedAnnotation?.color == .blue)
        harness.model.undo()
        #expect(harness.model.selectedAnnotation?.color == .red)
    }

    /// Letting go of Shift while the key stays down goes on with a repeat.
    @Test func aPressTheEdgeStoppedDoesNotJoinTheStepBefore() {
        let harness = CanvasHarness()
        harness.model.tool = .counter
        harness.click(at: CGPoint(x: 5, y: 30))
        harness.press(keyCode: kVK_LeftArrow, modifiers: .shift)
        #expect(center(harness) == CGPoint(x: -5, y: 30))

        harness.press(keyCode: kVK_LeftArrow, modifiers: .shift)
        harness.press(keyCode: kVK_LeftArrow, isRepeat: true)
        #expect(center(harness) == CGPoint(x: -6, y: 30))

        harness.model.undo()
        #expect(center(harness) == CGPoint(x: -5, y: 30))
    }

    /// The first press does nothing while the mouse has the mark; its
    /// repeats move the mark once the button is up.
    @Test func aPressTheMouseHeldUpDoesNotJoinTheStepBefore() {
        let harness = placedNumber()
        harness.model.tool = .select
        harness.press(keyCode: kVK_RightArrow)

        harness.mouseDown(at: CGPoint(x: 51, y: 30))
        harness.press(keyCode: kVK_DownArrow)
        harness.mouseUp(at: CGPoint(x: 51, y: 30))
        harness.press(keyCode: kVK_DownArrow, isRepeat: true)
        #expect(center(harness) == CGPoint(x: 51, y: 31))

        harness.model.undo()
        #expect(center(harness) == CGPoint(x: 51, y: 30))
    }

    @Test func aMarkCannotBeLostPastTheEdge() {
        let harness = placedNumber()
        harness.press(keyCode: kVK_LeftArrow, modifiers: .shift)
        for _ in 0..<50 { harness.press(keyCode: kVK_LeftArrow, modifiers: .shift, isRepeat: true) }

        #expect(harness.model.selectedAnnotation?.bounds.intersects(harness.model.visibleRect) == true)
    }

    @Test func aPenStrokeCanBeMovedAtOnceAndShowsItsFrame() {
        let harness = CanvasHarness()
        harness.model.tool = .pen
        harness.stroke(through: [CGPoint(x: 20, y: 20), CGPoint(x: 70, y: 40)])

        harness.press(keyCode: kVK_DownArrow)

        #expect(harness.shapes == [.pen([CGPoint(x: 20, y: 21), CGPoint(x: 70, y: 41)])])
        let edge = (0..<20).map { CGPoint(x: 14, y: 17 + CGFloat($0)) }
        #expect(edge.contains { harness.renderedPixel(at: $0) != .blue })
    }

    @Test func theKeysAreLeftAloneDuringADragAndWithOtherModifiers() {
        let harness = placedNumber()
        harness.press(keyCode: kVK_RightArrow, modifiers: .command)
        harness.press(keyCode: kVK_RightArrow, modifiers: .option)
        #expect(center(harness) == CGPoint(x: 50, y: 30))

        harness.mouseDown(at: CGPoint(x: 50, y: 30))
        harness.mouseDragged(to: CGPoint(x: 60, y: 30))
        harness.press(keyCode: kVK_RightArrow)
        harness.mouseUp(at: CGPoint(x: 60, y: 30))
        #expect(center(harness) == CGPoint(x: 60, y: 30))
        harness.model.undo()
        #expect(center(harness) == CGPoint(x: 50, y: 30))
    }

    /// The arrow keys go through the matches then, or through the pixels.
    @Test func reviewsAndPickColorKeepTheArrowKeys() {
        let harness = CanvasHarness()
        harness.model.tool = .redact
        harness.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 60, y: 25))
        let drawn = harness.shapes
        harness.model.redactionReview = RedactionReview(
            boxes: [CGRect(x: 10, y: 30, width: 20, height: 10), CGRect(x: 40, y: 30, width: 20, height: 10)]
        )

        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.model.redactionReview?.current == 1)
        #expect(harness.shapes == drawn)

        harness.press(keyCode: kVK_Escape)
        #expect(harness.model.selectedID != nil)
        harness.press(keyCode: kVK_ANSI_I, characters: "i")
        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.model.eyedropper.sample != nil)
        #expect(harness.shapes == drawn)
    }

    @Test func aNudgedBoxIsStillWhatFindSameTextLooksFor() {
        let harness = CanvasHarness()
        harness.model.tool = .redact
        harness.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 60, y: 25))

        harness.press(keyCode: kVK_DownArrow)

        #expect(harness.model.redactionSource == CGRect(x: 10, y: 11, width: 50, height: 15))
    }
}
