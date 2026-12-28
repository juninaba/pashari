import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing

@testable import Pashari

@MainActor
struct CropFrameTests {
    private func framed() -> CanvasHarness {
        let harness = CanvasHarness()
        harness.model.tool = .crop
        harness.drag(from: CGPoint(x: 20, y: 10), to: CGPoint(x: 80, y: 50))
        return harness
    }

    @Test func theFrameStaysToBeAdjustedUntilReturn() {
        let harness = framed()
        #expect(harness.model.pendingCrop == CGRect(x: 20, y: 10, width: 60, height: 40))
        #expect(harness.model.document.cropRect == nil)
        #expect(harness.canvas.frame.size == CGSize(width: 100, height: 60))

        harness.drag(from: CGPoint(x: 80, y: 30), to: CGPoint(x: 90, y: 30))
        harness.press(keyCode: kVK_Return)

        #expect(harness.model.pendingCrop == nil)
        #expect(harness.model.visibleRect == CGRect(x: 20, y: 10, width: 70, height: 40))
        #expect(harness.canvas.frame.size == CGSize(width: 70, height: 40))
        harness.canvas.undo(nil)
        #expect(harness.model.document.isEmpty)
        #expect(!harness.model.canUndo)
    }

    @Test(arguments: [
        (CGPoint(x: 20, y: 22), CGRect(x: 25, y: 10, width: 55, height: 40)),
        (CGPoint(x: 80, y: 38), CGRect(x: 20, y: 10, width: 65, height: 40)),
        (CGPoint(x: 38, y: 10), CGRect(x: 20, y: 13, width: 60, height: 37)),
        (CGPoint(x: 62, y: 50), CGRect(x: 20, y: 10, width: 60, height: 43)),
        (CGPoint(x: 20, y: 10), CGRect(x: 25, y: 13, width: 55, height: 37)),
        (CGPoint(x: 80, y: 10), CGRect(x: 20, y: 13, width: 65, height: 37)),
        (CGPoint(x: 80, y: 50), CGRect(x: 20, y: 10, width: 65, height: 43)),
        (CGPoint(x: 20, y: 50), CGRect(x: 25, y: 10, width: 55, height: 43)),
        (CGPoint(x: 86, y: 34), CGRect(x: 20, y: 10, width: 65, height: 40)),
        (CGPoint(x: 50, y: 30), CGRect(x: 25, y: 13, width: 60, height: 40)),
    ])
    func edgesCornersAndTheInsideCanBeDragged(from: CGPoint, expected: CGRect) {
        let harness = framed()
        harness.drag(from: from, to: CGPoint(x: from.x + 5, y: from.y + 3))
        #expect(harness.model.pendingCrop == expected)
    }

    @Test func theFrameStaysInsideThePictureAndOnWholePixels() {
        let harness = framed()
        harness.drag(from: CGPoint(x: 50, y: 30), to: CGPoint(x: 500, y: -500))
        #expect(harness.model.pendingCrop == CGRect(x: 40, y: 0, width: 60, height: 40))

        harness.drag(from: CGPoint(x: 40, y: 20), to: CGPoint(x: 10.3, y: 20))
        #expect(harness.model.pendingCrop == CGRect(x: 10.5, y: 0, width: 89.5, height: 40))

        harness.drag(from: CGPoint(x: 50, y: 20), to: CGPoint(x: 45.8, y: 24.2))
        #expect(harness.model.pendingCrop == CGRect(x: 6.5, y: 4, width: 89.5, height: 40))
    }

    @Test func anEdgeStopsBeforeTheOppositeOne() {
        let harness = framed()
        harness.drag(from: CGPoint(x: 20, y: 30), to: CGPoint(x: 95, y: 30))
        #expect(harness.model.pendingCrop?.maxX == 80)
        #expect((harness.model.pendingCrop?.width ?? 0) >= 1)
    }

    @Test func draggingACornerStraightDownKeepsTheWidthOfANarrowFrame() {
        let harness = framed()
        harness.model.pendingCrop = CGRect(x: 20, y: 10, width: 2, height: 20)
        harness.drag(from: CGPoint(x: 22, y: 30), to: CGPoint(x: 22, y: 40))
        #expect(harness.model.pendingCrop == CGRect(x: 20, y: 10, width: 2, height: 30))
    }

    @Test func theEdgeEndsWhereTheMouseIsReleased() {
        let harness = framed()
        harness.mouseDown(at: CGPoint(x: 80, y: 30))
        harness.mouseDragged(to: CGPoint(x: 85, y: 30))
        harness.mouseUp(at: CGPoint(x: 90, y: 30))
        #expect(harness.model.pendingCrop == CGRect(x: 20, y: 10, width: 70, height: 40))
    }

    @Test func aDragOutsideDrawsAnotherFrameAndASlipKeepsTheFirst() {
        let harness = framed()
        harness.drag(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 6, y: 5))
        harness.click(at: CGPoint(x: 97, y: 3))
        #expect(harness.model.pendingCrop == CGRect(x: 20, y: 10, width: 60, height: 40))

        harness.drag(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 42, y: 32))
        #expect(harness.model.pendingCrop == CGRect(x: 2, y: 2, width: 40, height: 30))
    }

    @Test func aDoubleClickInsideConfirms() {
        let harness = framed()
        harness.doubleClick(at: CGPoint(x: 50, y: 30))
        #expect(harness.model.visibleRect == CGRect(x: 20, y: 10, width: 60, height: 40))
        #expect(harness.model.pendingCrop == nil)
    }

    @Test func aSlipDuringADoubleClickDoesNotMoveTheFrame() {
        let harness = framed()
        harness.drag(from: CGPoint(x: 50, y: 30), to: CGPoint(x: 51.5, y: 31))
        #expect(harness.model.pendingCrop == CGRect(x: 20, y: 10, width: 60, height: 40))
    }

    @Test func escapeFirstCancelsTheDragThenTheFrame() {
        let harness = framed()
        harness.mouseDown(at: CGPoint(x: 80, y: 30))
        harness.mouseDragged(to: CGPoint(x: 90, y: 30))
        harness.press(keyCode: kVK_Escape)
        harness.mouseUp(at: CGPoint(x: 90, y: 30))
        #expect(harness.model.pendingCrop == CGRect(x: 20, y: 10, width: 60, height: 40))

        harness.press(keyCode: kVK_Escape)
        #expect(harness.model.pendingCrop == nil)
        #expect(harness.model.document.isEmpty)
        #expect(harness.model.tool == .crop)
    }

    @Test func undoTakesBackTheFrameBeforeThePicture() {
        let harness = CanvasHarness()
        harness.model.add(.counter(1, center: CGPoint(x: 20, y: 20)))
        harness.model.add(.counter(2, center: CGPoint(x: 40, y: 20)))
        harness.canvas.undo(nil)
        harness.model.tool = .crop
        harness.drag(from: CGPoint(x: 20, y: 10), to: CGPoint(x: 80, y: 50))
        #expect(harness.model.canUndo && !harness.model.canRedo)

        harness.canvas.redo(nil)
        #expect(harness.model.pendingCrop != nil && harness.shapes.count == 1)
        harness.canvas.undo(nil)
        #expect(harness.model.pendingCrop == nil && harness.shapes.count == 1)
        #expect(harness.model.canRedo)

        harness.mouseDown(at: CGPoint(x: 20, y: 10))
        harness.mouseDragged(to: CGPoint(x: 80, y: 50))
        harness.canvas.undo(nil)
        harness.mouseUp(at: CGPoint(x: 80, y: 50))
        #expect(harness.model.pendingCrop == nil && harness.shapes.count == 1)
    }

    @Test(arguments: [true, false])
    func anotherToolConfirmsTheFrame(byKey: Bool) {
        let harness = framed()
        if byKey {
            harness.press(keyCode: kVK_ANSI_C, characters: "c")
            #expect(harness.model.pendingCrop != nil)
            harness.press(keyCode: kVK_ANSI_A, characters: "a")
        } else {
            harness.model.tool = .arrow
        }
        #expect(harness.model.pendingCrop == nil)
        #expect(harness.model.visibleRect == CGRect(x: 20, y: 10, width: 60, height: 40))
        harness.canvas.undo(nil)
        #expect(harness.model.document.isEmpty)
    }

    @Test func aFrameAroundTheWholePictureChangesNothing() {
        let harness = CanvasHarness()
        harness.model.tool = .crop
        harness.drag(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 60))
        #expect(harness.model.pendingCrop != nil)
        harness.press(keyCode: kVK_Return)
        #expect(harness.model.pendingCrop == nil)
        #expect(!harness.model.canUndo)
    }

    @Test func aSecondCropStaysInsideTheFirst() {
        let harness = framed()
        harness.press(keyCode: kVK_Return)
        harness.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 40, y: 30))
        #expect(harness.model.pendingCrop == CGRect(x: 30, y: 20, width: 30, height: 20))
        harness.drag(from: CGPoint(x: 10, y: 20), to: CGPoint(x: -50, y: 20))
        #expect(harness.model.pendingCrop == CGRect(x: 20, y: 20, width: 40, height: 20))
    }

    @Test func whatWillBeCutOffIsDimmed() {
        let harness = framed()
        #expect(harness.renderedPixel(at: CGPoint(x: 50, y: 30)) == .blue)
        #expect(harness.renderedPixel(at: CGPoint(x: 5, y: 30)).blue < 200)
    }
}

@MainActor
struct CropFrameWindowTests {
    private func framed(frame: CGRect = CGRect(x: 20, y: 10, width: 60, height: 40)) -> AnnotationEditorWindowController {
        let editor = AnnotationEditorWindowController(
            model: makeModel(), pasteboard: .withUniqueName(), showError: { error, _ in Issue.record(error) }
        )
        editor.window.layoutIfNeeded()
        editor.model.tool = .crop
        editor.model.pendingCrop = frame
        return editor
    }

    @Test func closingCopyingAndPinningLeaveOutWhatTheFrameLeavesOut() async throws {
        var results: [Screenshot?] = []
        let closed = framed()
        closed.onClose = { results.append($0) }
        closed.window.close()

        let pinned = framed()
        pinned.onPin = { results.append($0) }
        await pinned.pinToScreen()?.value

        #expect(results.map { $0?.pointSize } == [CGSize(width: 60, height: 40), CGSize(width: 60, height: 40)])

        let copied = framed()
        copied.copyImage(nil)
        #expect(copied.model.document.cropRect == CGRect(x: 20, y: 10, width: 60, height: 40))
        #expect(copied.model.isExporting)
        while copied.model.isExporting, copied.window.delegate != nil { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func copyingInTheMiddleOfAnAdjustmentUsesWhatIsOnScreen() throws {
        let editor = framed()
        var result: Screenshot?
        editor.onClose = { result = $0 }
        editor.canvas.mouseDown(with: mouse(.leftMouseDown, at: CGPoint(x: 80, y: 30), in: editor))
        editor.canvas.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: 90, y: 30), in: editor))
        editor.window.close()
        #expect(result?.pointSize == CGSize(width: 70, height: 40))
    }

    @Test func removingTheBackgroundWorksOnTheFramedPart() async throws {
        let editor = framed()
        editor.onClose = nil
        var size: CGSize?
        let search = try #require(editor.removeBackground { image in
            size = CGSize(width: image.width, height: image.height)
            let outline = CGPath(rect: CGRect(x: 0, y: 0, width: 0.5, height: 1), transform: nil)
            return FoundSubjects(outlines: [outline, outline]) { _ in await TestImages.make(width: 1, height: 1) }
        })
        await search.value

        #expect(size == CGSize(width: 120, height: 80))
        #expect(editor.model.pendingCrop == nil)
        #expect(editor.model.subjectReview?.outlines.count == 2)
    }

    @Test(arguments: [0.25, 1, 4])
    func aFrameAlongThePicturesEdgeCanBeGrabbedOnBothSides(zoom: CGFloat) throws {
        let editor = framed(frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        editor.onClose = nil
        let scrollView = try #require(editor.canvas.enclosingScrollView)
        scrollView.magnification = zoom
        let outside = min(8, 11 * zoom) / zoom

        for x in [-outside, min(8 / zoom, 100 / 5)] {
            editor.model.pendingCrop = CGRect(x: 0, y: 0, width: 100, height: 60)
            let down = mouse(.leftMouseDown, at: CGPoint(x: x, y: 30), in: editor)
            #expect(isOnCanvas(down, in: editor))
            editor.canvas.mouseDown(with: down)
            editor.canvas.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: x + 30, y: 30), in: editor))
            editor.canvas.mouseUp(with: mouse(.leftMouseUp, at: CGPoint(x: x + 30, y: 30), in: editor))
            #expect(editor.model.pendingCrop == CGRect(x: 30, y: 0, width: 70, height: 60))
        }

        editor.model.pendingCrop = nil
        let press = mouse(.leftMouseDown, at: CGPoint(x: -outside, y: 30), in: editor)
        #expect(!isOnCanvas(press, in: editor))
    }

    @Test func theButtonsForTheFrameFitTheToolbar() throws {
        let editor = framed()
        editor.onClose = nil
        editor.window.layoutIfNeeded()
        let toolbar = try #require(
            editor.window.contentView?.subviews.first { $0 is NSHostingView<EditorToolbarView> }
        )
        #expect(toolbar.fittingSize.width <= editor.window.contentMinSize.width)
    }

    private func isOnCanvas(_ event: NSEvent, in editor: AnnotationEditorWindowController) -> Bool {
        guard let content = editor.window.contentView else { return false }
        return content.hitTest(content.convert(event.locationInWindow, from: nil)) === editor.canvas
    }

    private func mouse(
        _ type: NSEvent.EventType, at point: CGPoint, in editor: AnnotationEditorWindowController
    ) -> NSEvent {
        NSEvent.mouseEvent(
            with: type,
            location: editor.canvas.convert(point, to: nil),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: editor.window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
    }
}
