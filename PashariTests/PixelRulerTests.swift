import AppKit
import Carbon.HIToolbox
import Testing

@testable import Pashari

@MainActor
struct PixelBoundariesTests {
    @Test func findsBothEdgesOfAShapeAndTheEndsOfTheImage() {
        let image = TestImages.make(width: 100, height: 60, patchRect: CGRect(x: 20, y: 10, width: 30, height: 15))

        #expect(PixelBoundaries.find(in: image, along: .horizontal, line: 12, within: 0..<100) == [0, 20, 50, 100])
        // Rows count from the top.
        #expect(PixelBoundaries.find(in: image, along: .vertical, line: 30, within: 0..<60) == [0, 10, 25, 60])
        #expect(PixelBoundaries.find(in: image, along: .horizontal, line: 9, within: 0..<100) == [0, 100])
        #expect(PixelBoundaries.find(in: image, along: .horizontal, line: 25, within: 0..<100) == [0, 100])
    }

    @Test func staysWithinTheGivenRange() {
        let image = TestImages.make(width: 100, height: 60, patchRect: CGRect(x: 20, y: 10, width: 30, height: 15))

        #expect(PixelBoundaries.find(in: image, along: .horizontal, line: 12, within: 30..<80) == [30, 50, 80])
        #expect(PixelBoundaries.find(in: image, along: .vertical, line: 30, within: 12..<40) == [12, 25, 40])
    }

    @Test(arguments: [[255, 255, 230, 0, 0], [0, 0, 230, 255, 255]])
    func anAntialiasedEdgeIsOneBoundaryAtItsLargestStep(greys: [Int]) {
        let boundary = greys[0] == 255 ? 3 : 2
        #expect(boundaries(in: greys) == [0, boundary, 5])
    }

    @Test func aThinLineHasTwoBoundaries() {
        #expect(boundaries(in: [255, 255, 200, 255, 255]) == [0, 2, 3, 5])
    }

    @Test func aPaleCardIsFoundButAGradientIsNot() {
        #expect(boundaries(in: [255, 255, 250, 250]) == [0, 2, 4])
        #expect(boundaries(in: Array(stride(from: 255, to: 55, by: -4))) == [0, 50])
    }

    /// The boundaries of a row with these grey levels.
    private func boundaries(in greys: [Int]) -> [Int] {
        let image = PixelRulerImages.row(greys)
        return PixelBoundaries.find(in: image, along: .horizontal, line: 0, within: 0..<greys.count)
    }
}

@MainActor
struct PixelRulerKeyTests {
    @Test func oppositeArrowsMeasureTheWholeGapBetweenTwoButtons() {
        let harness = makeHarness()
        harness.point(at: CGPoint(x: 45, y: 15))  // Pixel (90, 30).

        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.canvas.ruler.guide?.start == 90)
        #expect(harness.canvas.ruler.guide?.end == 121)

        harness.press(keyCode: kVK_LeftArrow)
        #expect(harness.canvas.ruler.guide?.start == 60)
        #expect(harness.canvas.ruler.guide?.length == 61)
        #expect(harness.canvas.ruler.guide?.line == 30)
        #expect(harness.shapes.isEmpty)
        #expect(!harness.model.canUndo)
    }

    @Test func insideAButtonTheArrowsMeasureTheButton() {
        let harness = makeHarness()
        harness.point(at: CGPoint(x: 20, y: 15))

        harness.press(keyCode: kVK_LeftArrow)
        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.canvas.ruler.guide?.length == 40)

        // The other axis starts over from the pointer.
        harness.press(keyCode: kVK_DownArrow)
        harness.press(keyCode: kVK_UpArrow)
        #expect(harness.canvas.ruler.guide?.axis == .vertical)
        #expect(harness.canvas.ruler.guide?.length == 30)
    }

    @Test func theSameArrowGoesOnAndShiftGoesBack() {
        let harness = makeHarness()
        harness.point(at: CGPoint(x: 45, y: 15))

        harness.press(keyCode: kVK_RightArrow)
        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.canvas.ruler.guide?.end == 180)
        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.canvas.ruler.guide?.end == 200)
        // The edge of the image is the end.
        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.canvas.ruler.guide?.end == 200)

        for expected in [180, 121, 121] {
            harness.press(keyCode: kVK_RightArrow, modifiers: .shift)
            #expect(harness.canvas.ruler.guide?.end == expected)
        }

        // It never goes past the pixel the measurement started from.
        harness.press(keyCode: kVK_LeftArrow)
        harness.press(keyCode: kVK_LeftArrow, modifiers: .shift)
        #expect(harness.canvas.ruler.guide?.start == 60)
    }

    @Test(arguments: [
        (CGPoint(x: 29, y: 15), CGPoint(x: 30, y: 15), 60, 121),  // Right, into the gap.
        (CGPoint(x: 20, y: 24), CGPoint(x: 20, y: 27), 0, 200),  // Down, out of the button.
    ])
    func aShortMoveIntoTheNextElementStartsANewMeasurement(from: CGPoint, to: CGPoint, start: Int, end: Int) {
        let harness = makeHarness()
        harness.point(at: from)
        harness.press(keyCode: kVK_LeftArrow)
        // One side is enough.
        harness.point(at: to)
        harness.press(keyCode: kVK_LeftArrow)
        harness.press(keyCode: kVK_RightArrow)

        #expect(harness.canvas.ruler.guide?.start == start)
        #expect(harness.canvas.ruler.guide?.end == end)
    }

    @Test func aShortMovePastACornerGoesOnWithTheMeasurement() {
        let harness = makeHarness()
        // Below the button, then beside it, without touching it.
        harness.point(at: CGPoint(x: 29.2, y: 26.2))
        harness.press(keyCode: kVK_LeftArrow)
        harness.point(at: CGPoint(x: 31.2, y: 24.2))
        harness.press(keyCode: kVK_RightArrow)

        #expect(harness.canvas.ruler.guide?.start == 0)
        #expect(harness.canvas.ruler.guide?.end == 200)
    }

    @Test(arguments: [0.25, 0.7, 1, 4] as [CGFloat], [3, 4.000000000000045] as [CGFloat])
    func aTremblingPointerGoesOnWithTheMeasurement(zoom: CGFloat, distance: CGFloat) {
        let ruler = PixelRuler(model: PixelRulerImages.twoButtonsModel())
        let harness = makeHarness()
        let start = CGPoint(x: 35, y: 15)
        // Still in the gap. The second distance is 4, converted at 120%.
        let end = CGPoint(x: 35 + distance / zoom, y: 15)

        #expect(ruler.keyDown(with: harness.keyEvent(keyCode: kVK_LeftArrow), pointer: start, zoom: zoom))
        #expect(ruler.keyDown(with: harness.keyEvent(keyCode: kVK_RightArrow), pointer: end, zoom: zoom))

        #expect(ruler.guide?.length == 61)
    }

    @Test(arguments: [
        (CGFloat(0), 0, 20), (30, 60, 121), (60.4, 60, 121), (99.9, 180, 200),
        // 30, as converted from the window at 120%.
        (29.99999999999943, 60, 121),
    ])
    func thePixelUnderThePointerCountsAtAnEdge(x: CGFloat, start: Int, end: Int) {
        let harness = makeHarness()
        harness.point(at: CGPoint(x: x, y: 15))

        harness.press(keyCode: kVK_LeftArrow)
        harness.press(keyCode: kVK_RightArrow)

        #expect(harness.canvas.ruler.guide?.start == start)
        #expect(harness.canvas.ruler.guide?.end == end)
    }

    @Test func anAntialiasedEdgeIsNotCrossedHalfway() {
        // The gap is 2..<7. Pixel 6 is the edge's, but belongs to the gap.
        let image = PixelRulerImages.row([0, 0, 255, 255, 255, 255, 230, 0, 0, 0])
        let ruler = PixelRuler(model: EditorModel(screenshot: Screenshot(image: image, scale: 1, capturedAt: Date())))
        let harness = makeHarness()

        #expect(ruler.keyDown(with: harness.keyEvent(keyCode: kVK_LeftArrow), pointer: CGPoint(x: 5, y: 0), zoom: 1))
        #expect(ruler.keyDown(with: harness.keyEvent(keyCode: kVK_RightArrow), pointer: CGPoint(x: 6, y: 0), zoom: 1))

        #expect(ruler.guide?.length == 5)
    }

    @Test func movingThePointerStartsANewMeasurement() {
        let harness = makeHarness()
        harness.point(at: CGPoint(x: 45, y: 15))
        harness.press(keyCode: kVK_LeftArrow)

        // Further than a trembling finger, in the same gap.
        harness.point(at: CGPoint(x: 55, y: 15))
        harness.press(keyCode: kVK_RightArrow)

        #expect(harness.canvas.ruler.guide?.start == 110)
        #expect(harness.canvas.ruler.guide?.end == 121)
    }

    @Test func theCropIsTheEdge() {
        let harness = makeHarness()
        harness.model.crop(to: CGRect(x: 35, y: 10, width: 20, height: 40))
        // The canvas now starts at the crop's corner.
        harness.point(at: CGPoint(x: 5, y: 5))

        harness.press(keyCode: kVK_LeftArrow)
        harness.press(keyCode: kVK_RightArrow)

        #expect(harness.canvas.ruler.guide?.start == 70)
        #expect(harness.canvas.ruler.guide?.end == 110)
        #expect(harness.canvas.ruler.guide?.line == 30)
    }

    @Test func keptDimensionsAreNotInTheWay() {
        let harness = makeHarness()
        // Down the middle of the gap.
        harness.drag(from: CGPoint(x: 45, y: 5), to: CGPoint(x: 45, y: 55))
        harness.press(keyCode: kVK_Return)

        harness.point(at: CGPoint(x: 38, y: 15))
        harness.press(keyCode: kVK_LeftArrow)
        harness.press(keyCode: kVK_RightArrow)

        #expect(harness.canvas.ruler.guide?.length == 61)
    }

    @Test func otherToolsAndShortcutsKeepTheirArrowKeys() {
        let harness = makeHarness()
        harness.point(at: CGPoint(x: 45, y: 15))
        harness.press(keyCode: kVK_RightArrow, modifiers: .command)
        harness.press(keyCode: kVK_RightArrow, modifiers: .option)
        #expect(harness.canvas.ruler.guide == nil)

        harness.model.tool = .select
        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.canvas.ruler.guide == nil)

        // Choosing among matches comes before measuring.
        harness.model.tool = .measure
        harness.model.redactionReview = RedactionReview(
            boxes: [CGRect(x: 0, y: 0, width: 5, height: 5), CGRect(x: 10, y: 0, width: 5, height: 5)]
        )
        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.canvas.ruler.guide == nil)
        #expect(harness.model.redactionReview?.current == 1)
    }

    @Test func nothingIsMeasuredAwayFromThePictureOrWhileBusy() {
        let harness = makeHarness()
        harness.point(at: CGPoint(x: 250, y: 15))
        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.canvas.ruler.guide == nil)

        harness.point(at: CGPoint(x: 45, y: 15))
        harness.model.isExporting = true
        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.canvas.ruler.guide == nil)
    }
}

@MainActor
struct PixelRulerDragTests {
    @Test(arguments: [false, true])
    func aDragMeasuresTheSameInBothDirections(reversed: Bool) {
        let harness = makeHarness()
        // Between pixels: 20.4 and 60.8 are nearest to the edges 20 and 61.
        let points = [CGPoint(x: 10.2, y: 15.3), CGPoint(x: 30.4, y: 18)]

        harness.stroke(through: reversed ? points.reversed() : points)

        #expect(harness.canvas.ruler.guide?.axis == .horizontal)
        #expect(harness.canvas.ruler.guide?.start == 20)
        #expect(harness.canvas.ruler.guide?.end == 61)
        #expect(harness.canvas.ruler.guide?.line == (reversed ? 36 : 30))
        #expect(harness.shapes.isEmpty)
    }

    @Test func theLongerSideOfTheDragDecidesTheDirection() {
        let harness = makeHarness()

        harness.drag(from: CGPoint(x: 20, y: 50), to: CGPoint(x: 25, y: 10))

        #expect(harness.canvas.ruler.guide?.axis == .vertical)
        #expect(harness.canvas.ruler.guide?.line == 40)
        #expect(harness.canvas.ruler.guide?.length == 80)
    }

    @Test func theDragEndsWhereTheButtonIsReleased() {
        let harness = makeHarness()
        harness.mouseDown(at: CGPoint(x: 10, y: 15))
        harness.mouseDragged(to: CGPoint(x: 29.5, y: 15))
        harness.mouseUp(at: CGPoint(x: 30, y: 15))

        #expect(harness.canvas.ruler.guide?.length == 40)
    }

    @Test func aDragEndingHalfwayBetweenPixelsIsNotAPixelShort() {
        let model = EditorModel(screenshot: Screenshot(
            image: TestImages.make(width: 1000, height: 100), scale: 1, capturedAt: Date()
        ))
        let ruler = PixelRuler(model: model)
        // 417.5, as converted from the window at 120%.
        let end = CGPoint(x: 417.49999999999994, y: 50)

        ruler.mouseDown(at: CGPoint(x: 397.5, y: 50), zoom: 1.2, shown: model.visibleRect)
        ruler.mouseUp(at: end)

        #expect(ruler.guide?.length == 20)
    }

    @Test func aDragPastTheImageStopsAtItsEdge() {
        let harness = makeHarness()

        harness.drag(from: CGPoint(x: 50, y: 30), to: CGPoint(x: -400, y: 30))

        #expect(harness.canvas.ruler.guide?.start == 0)
        #expect(harness.canvas.ruler.guide?.end == 100)
    }

    @Test func aDragPastTheImageKeepsItsDirectionAndItsEnd() {
        let harness = makeHarness()
        // Inside the image, this drag is higher than it is wide.
        harness.drag(from: CGPoint(x: 98, y: 15), to: CGPoint(x: 110, y: 18))

        #expect(harness.canvas.ruler.guide?.axis == .horizontal)
        #expect(harness.canvas.ruler.guide?.start == 196)
        #expect(harness.canvas.ruler.guide?.end == 200)

        // Far from where the button was released, but not from the edge.
        harness.point(at: CGPoint(x: 98, y: 15))
        harness.press(keyCode: kVK_LeftArrow)

        #expect(harness.canvas.ruler.guide?.start == 180)
        #expect(harness.canvas.ruler.guide?.end == 197)
    }

    @Test func theArrowKeysFinishARoughDrag() {
        let harness = makeHarness()
        // A little inside the gap on the left, a little past it on the right.
        harness.drag(from: CGPoint(x: 32, y: 15), to: CGPoint(x: 63, y: 15))
        harness.point(at: CGPoint(x: 63, y: 15))

        harness.press(keyCode: kVK_LeftArrow)
        harness.press(keyCode: kVK_RightArrow, modifiers: .shift)

        #expect(harness.canvas.ruler.guide?.start == 60)
        #expect(harness.canvas.ruler.guide?.end == 121)
    }

    @Test(arguments: [
        (CGFloat(28), CGFloat(31), 62),  // Short of the button's edge, then past it: a new measurement.
        (30, 29, 30),  // On the edge: the drag goes on.
    ])
    func afterADragOnlyTheEdgeItEndedOnMayBeCrossed(dragEnd: CGFloat, pointer: CGFloat, start: Int) {
        let harness = makeHarness()
        harness.drag(from: CGPoint(x: 15, y: 15), to: CGPoint(x: dragEnd, y: 15))

        harness.point(at: CGPoint(x: pointer, y: 15))
        harness.press(keyCode: kVK_RightArrow)

        #expect(harness.canvas.ruler.guide?.start == start)
        #expect(harness.canvas.ruler.guide?.end == 121)
    }

    @Test func aDragBelowAButtonDoesNotGoOnInsideIt() {
        let harness = makeHarness()
        // It ends level with the button's right edge.
        harness.drag(from: CGPoint(x: 15, y: 26), to: CGPoint(x: 30, y: 26))

        harness.point(at: CGPoint(x: 29, y: 24))
        harness.press(keyCode: kVK_RightArrow)
        harness.press(keyCode: kVK_LeftArrow)

        #expect(harness.canvas.ruler.guide?.start == 20)
        #expect(harness.canvas.ruler.guide?.end == 60)
    }

    @Test func aClickElsewhereClearsTheGuide() {
        let harness = makeHarness()
        harness.drag(from: CGPoint(x: 10, y: 50), to: CGPoint(x: 80, y: 50))
        #expect(harness.canvas.ruler.guide != nil)

        harness.click(at: CGPoint(x: 5, y: 5))

        #expect(harness.canvas.ruler.guide == nil)
        #expect(harness.shapes.isEmpty)
    }

    @Test func theMeasuredPixelsDoNotDependOnTheZoom() {
        for zoom in [0.25, 1, 3] as [CGFloat] {
            let model = PixelRulerImages.twoButtonsModel()
            model.tool = .measure
            let canvas = AnnotationCanvasView(model: model)
            let scrollView = NSScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
            scrollView.allowsMagnification = true
            scrollView.minMagnification = 0.1
            scrollView.documentView = canvas
            let window = NSWindow(contentRect: scrollView.frame, styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = scrollView
            scrollView.magnification = zoom
            #expect(canvas.convert(CGSize(width: 1, height: 1), to: nil).width == zoom)
            func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(
                    with: type, location: canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                )!
            }

            canvas.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 30, y: 15)))
            canvas.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 60.5, y: 15)))
            canvas.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 60.5, y: 15)))

            #expect(canvas.ruler.guide?.start == 60)
            #expect(canvas.ruler.guide?.end == 121)
        }
    }
}

@MainActor
struct PixelRulerResultTests {
    @Test func onlyAKeptGuideGoesIntoThePictureAndItsHistory() throws {
        let harness = makeHarness()
        let original = harness.model.screenshot.image
        harness.drag(from: CGPoint(x: 10, y: 45), to: CGPoint(x: 80, y: 45))
        #expect(harness.renderedPixel(at: CGPoint(x: 20, y: 45)) != PixelRulerImages.background)
        #expect(try harness.model.flattened().image === original)

        harness.press(keyCode: kVK_Return)
        #expect(harness.canvas.ruler.guide == nil)
        #expect(harness.dimensions.map(\.label) == ["140 px"])
        #expect(try harness.model.flattened().image !== original)

        harness.canvas.undo(nil)
        #expect(harness.shapes.isEmpty)
        #expect(!harness.model.canUndo)
        harness.canvas.redo(nil)
        #expect(harness.dimensions.map(\.pixels) == [140])
    }

    @Test func clickingTheLabelKeepsTheGuide() {
        let harness = makeHarness()
        harness.drag(from: CGPoint(x: 10, y: 45), to: CGPoint(x: 80, y: 45))

        // The label is centred above the line.
        harness.click(at: CGPoint(x: 45, y: 32))

        #expect(harness.dimensions.map(\.pixels) == [140])
        #expect(harness.canvas.ruler.guide == nil)
    }

    @Test func theLabelOfAGuideScrolledAwayCannotBeClicked() {
        let ruler = PixelRuler(model: PixelRulerImages.twoButtonsModel())
        ruler.mouseDown(at: CGPoint(x: 5, y: 45), zoom: 1, shown: CGRect(x: 0, y: 0, width: 100, height: 60))
        ruler.mouseUp(at: CGPoint(x: 35, y: 45))

        func canClickLabel(shown: CGRect) -> Bool {
            stride(from: shown.minX, to: shown.maxX, by: 2).contains { x in
                ruler.isLabel(at: CGPoint(x: x, y: 32), zoom: 1, shown: shown)
            }
        }
        #expect(canClickLabel(shown: CGRect(x: 30, y: 0, width: 70, height: 60)))
        #expect(!canClickLabel(shown: CGRect(x: 40, y: 0, width: 60, height: 60)))
    }

    @Test func escapeClearsTheGuideAndEndsTheDrag() {
        let harness = makeHarness()
        harness.mouseDown(at: CGPoint(x: 10, y: 45))
        harness.mouseDragged(to: CGPoint(x: 50, y: 45))

        harness.press(keyCode: kVK_Escape)
        harness.mouseDragged(to: CGPoint(x: 80, y: 45))
        harness.mouseUp(at: CGPoint(x: 80, y: 45))

        #expect(harness.canvas.ruler.guide == nil)
        harness.press(keyCode: kVK_Return)
        #expect(harness.shapes.isEmpty)
    }

    @Test func keysWaitForTheMouseButton() {
        let harness = makeHarness()
        harness.mouseDown(at: CGPoint(x: 10, y: 45))
        harness.mouseDragged(to: CGPoint(x: 50, y: 45))
        harness.point(at: CGPoint(x: 50, y: 45))

        harness.press(keyCode: kVK_Return)
        harness.press(keyCode: kVK_RightArrow)

        #expect(harness.shapes.isEmpty)
        #expect(harness.canvas.ruler.guide?.length == 80)
    }

    @Test func copyingSwitchingToolsAndUndoDropTheGuide() {
        let harness = makeHarness()
        let actions: [() -> Void] = [
            { harness.canvas.finishEditing() },
            { harness.model.tool = .arrow },
            { harness.canvas.undo(nil) },
        ]
        for action in actions {
            harness.model.tool = .measure
            harness.drag(from: CGPoint(x: 10, y: 45), to: CGPoint(x: 80, y: 45))
            #expect(harness.canvas.ruler.guide != nil)
            action()
            #expect(harness.canvas.ruler.guide == nil)
        }
        #expect(harness.shapes.isEmpty)
    }

    @Test func theExportedBarCoversExactlyTheMeasuredPixels() throws {
        let harness = makeHarness()
        harness.model.color = .red
        harness.model.size = .small
        // The row of pixels at y 90, below the buttons.
        harness.drag(from: CGPoint(x: 10, y: 45), to: CGPoint(x: 80.5, y: 45))
        harness.press(keyCode: kVK_Return)

        let result = try harness.model.flattened()

        let red = TestImages.pixel(of: result.image, x: 100, y: 90)
        #expect(red.red > 200 && red.green < 80)
        #expect(TestImages.pixel(of: result.image, x: 20, y: 90) == red)
        #expect(TestImages.pixel(of: result.image, x: 160, y: 90) == red)
        #expect(TestImages.pixel(of: result.image, x: 19, y: 90) == PixelRulerImages.background)
        #expect(TestImages.pixel(of: result.image, x: 161, y: 90) == PixelRulerImages.background)
    }

    @Test func aSinglePixelIsStillDrawn() throws {
        let model = PixelRulerImages.twoButtonsModel()
        model.add(.dimension(PixelDimension(
            from: CGPoint(x: 45, y: 45.25), to: CGPoint(x: 45.5, y: 45.25), scale: 2, frame: model.visibleRect
        )))

        let image = try model.flattened().image

        #expect(TestImages.pixel(of: image, x: 90, y: 90) != PixelRulerImages.background)
        #expect(TestImages.pixel(of: image, x: 89, y: 90) == PixelRulerImages.background)
        #expect(TestImages.pixel(of: image, x: 91, y: 90) == PixelRulerImages.background)
    }

    @Test func aKeptDimensionCanBeSelectedMovedAndRestyled() throws {
        let harness = makeHarness()
        harness.drag(from: CGPoint(x: 10, y: 45), to: CGPoint(x: 80, y: 45))
        harness.press(keyCode: kVK_Return)
        harness.model.tool = .select

        harness.drag(from: CGPoint(x: 20, y: 45), to: CGPoint(x: 25, y: 48))
        harness.model.chooseColor(.blue)
        harness.model.chooseSize(.small)

        let mark = try #require(harness.model.document.annotations.first)
        #expect(mark.color == .blue && mark.size == .small)
        #expect(mark.handles().isEmpty)
        let dimension = try #require(harness.dimensions.first)
        #expect(dimension.from.x == 15 && dimension.to.x == 85)
        #expect(dimension.pixels == 140)

        harness.press(keyCode: kVK_Delete)
        #expect(harness.shapes.isEmpty)
    }
}

@MainActor
struct PixelDimensionLayoutTests {
    private let frame = CGRect(x: 0, y: 0, width: 300, height: 200)

    @Test(arguments: StrokeSize.allCases)
    func theLabelStaysInThePictureAtItsEdges(size: StrokeSize) {
        let spans: [(CGPoint, CGPoint)] = [
            (CGPoint(x: 0, y: 0.5), CGPoint(x: 6, y: 0.5)),
            (CGPoint(x: 294, y: 199.5), CGPoint(x: 300, y: 199.5)),
            (CGPoint(x: 299.5, y: 0), CGPoint(x: 299.5, y: 6)),
            (CGPoint(x: 0.5, y: 194), CGPoint(x: 0.5, y: 200)),
        ]
        for (from, to) in spans {
            let layout = PixelDimension(from: from, to: to, scale: 1, frame: frame).layout(size: size)
            #expect(frame.contains(layout.labelBox))
            #expect(!layout.bars.contains { $0.intersects(layout.labelBox) })
        }
    }

    @Test(arguments: [
        CGSize(width: 24, height: 60), CGSize(width: 60, height: 30), CGSize(width: 32, height: 32),
        CGSize(width: 200, height: 8),
    ])
    func theWholeLabelFitsInATinyPicture(size: CGSize) {
        let frame = CGRect(origin: CGPoint(x: 10, y: 20), size: size)
        let lines = [
            (CGPoint(x: frame.minX, y: frame.minY + 0.25), CGPoint(x: frame.maxX, y: frame.minY + 0.25)),
            (CGPoint(x: frame.midX, y: frame.minY), CGPoint(x: frame.midX, y: frame.maxY)),
            (CGPoint(x: frame.minX, y: frame.midY), CGPoint(x: frame.maxX, y: frame.midY)),
        ]
        for (from, to) in lines {
            let layout = PixelDimension(from: from, to: to, scale: 2, frame: frame).layout(size: .large)
            #expect(frame.insetBy(dx: -0.1, dy: -0.1).contains(layout.labelBox))
            #expect(layout.fontSize > 4)
            // The line can still be seen on both sides of the label.
            #expect(!layout.labelBox.contains(from) && !layout.labelBox.contains(to))
        }
    }

    @Test func theBarsNeverReachPastTheMeasuredLength() {
        for length in 1...40 {
            let dimension = PixelDimension(
                from: CGPoint(x: 50, y: 60.5), to: CGPoint(x: 50 + CGFloat(length), y: 60.5), scale: 1, frame: frame
            )
            let bars = dimension.layout(size: .large).bars
            #expect(bars.map(\.minX).min() == 50)
            #expect(bars.map(\.maxX).max() == 50 + CGFloat(length))
            #expect(dimension.pixels == length)
        }
    }

    @Test func aMovedLineIsDrawnAsLongAsItsLabelSays() {
        // Moved at 120%, the ends came out on both sides of half a pixel.
        let dimension = PixelDimension(
            from: CGPoint(x: 417.49999999999994, y: 60.5), to: CGPoint(x: 517.5, y: 60.5), scale: 1,
            frame: CGRect(x: 0, y: 0, width: 1000, height: 100)
        )
        let bars = dimension.layout(size: .medium).bars

        #expect(dimension.pixels == 100)
        #expect(bars.map(\.maxX).max()! - bars.map(\.minX).min()! == 100)
    }

    @Test func movingKeepsTheLengthAndTheLabelInPlace() {
        let dimension = PixelDimension(
            from: CGPoint(x: 10.5, y: 0.25), to: CGPoint(x: 50, y: 0.25), scale: 2, frame: frame
        )

        let moved = dimension.translated(by: CGSize(width: 3.3, height: 40.7))

        #expect(moved.pixels == 79)
        let before = dimension.layout(size: .medium).labelBox
        let after = moved.layout(size: .medium).labelBox
        #expect(abs(after.minX - before.minX - 3.3) < 0.001)
        #expect(abs(after.minY - before.minY - 40.7) < 0.001)
    }
}

// MARK: - Helpers

@MainActor
private func makeHarness() -> CanvasHarness {
    let harness = CanvasHarness(model: PixelRulerImages.twoButtonsModel())
    harness.model.tool = .measure
    return harness
}

private extension CanvasHarness {
    var dimensions: [PixelDimension] {
        shapes.compactMap { if case .dimension(let dimension) = $0 { dimension } else { nil } }
    }

    /// Rests the pointer at `point`, in the canvas's own coordinates.
    func point(at point: CGPoint) {
        let location = canvas.convert(point, to: nil)
        canvas.pointerLocation = { location }
    }
}

enum PixelRulerImages {
    static let background = TestImages.RGBA(red: 255, green: 255, blue: 255, alpha: 255)

    /// 200 x 120 pixels, 100 x 60 points: two buttons on white, at pixels
    /// x 20..<60 and x 121..<180, both y 20..<50.
    @MainActor
    static func twoButtonsModel() -> EditorModel {
        let first = TestImages.make(
            width: 200, height: 120, background: background, patch: .blue,
            patchRect: CGRect(x: 20, y: 20, width: 40, height: 30)
        )
        let context = makeContext(width: 200, height: 120)
        context.draw(first, in: CGRect(x: 0, y: 0, width: 200, height: 120))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 121, y: 70, width: 59, height: 30))
        return EditorModel(screenshot: Screenshot(image: context.makeImage()!, scale: 2, capturedAt: Date()))
    }

    /// One row of pixels with these grey levels.
    static func row(_ greys: [Int]) -> CGImage {
        let context = makeContext(width: greys.count, height: 1)
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        for (index, grey) in greys.enumerated() {
            for channel in 0..<3 { bytes[index * 4 + channel] = UInt8(grey) }
            bytes[index * 4 + 3] = 255
        }
        return context.makeImage()!
    }

    private static func makeContext(width: Int, height: Int) -> CGContext {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }
}
