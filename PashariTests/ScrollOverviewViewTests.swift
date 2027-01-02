import AppKit
import Testing

@testable import Pashari

struct ScrollOverviewPlacementTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 870)
    private let barSize = CGSize(width: 480, height: 44)

    @Test func itGoesToTheRightOfTheAreaFromItsTopEdge() throws {
        let area = CGRect(x: 300, y: 200, width: 800, height: 500)

        #expect(try frame(nextTo: area) == CGRect(x: 1112, y: 200, width: 100, height: 500))
    }

    @Test func itGoesToTheLeftWhenTheRightIsNarrower() throws {
        let area = CGRect(x: 400, y: 200, width: 1000, height: 500)

        #expect(try frame(nextTo: area) == CGRect(x: 288, y: 200, width: 100, height: 500))
    }

    @Test func itGetsNarrowerWhenThereIsLittleRoom() throws {
        let area = CGRect(x: 10, y: 200, width: 1336, height: 500)

        let frame = try frame(nextTo: area)

        #expect(frame.width == 70)
        #expect(frame.maxX == screen.maxX - 12)
    }

    @Test func thereIsNoneWithoutRoomOnEitherSide() {
        let area = CGRect(x: 40, y: 200, width: 1360, height: 500)

        #expect(ScrollOverviewPlacement.frame(nextTo: area, avoiding: bar(for: area), in: screen) == nil)
    }

    @Test func aLowAreaGetsATallerOverviewThatStaysOnTheScreen() throws {
        let high = CGRect(x: 300, y: 600, width: 800, height: 200)
        #expect(try frame(nextTo: high) == CGRect(x: 1112, y: 440, width: 100, height: 360))

        let low = CGRect(x: 300, y: 70, width: 800, height: 200)
        #expect(try frame(nextTo: low) == CGRect(x: 1112, y: 12, width: 100, height: 360))
    }

    @Test(arguments: [
        CGRect(x: 60, y: 90, width: 500, height: 720),
        CGRect(x: 800, y: 20, width: 600, height: 830),
        CGRect(x: 700, y: 300, width: 200, height: 400),
        CGRect(x: 700, y: 10, width: 200, height: 400),
        CGRect(x: 0, y: 300, width: 100, height: 300),
        CGRect(x: 1340, y: 0, width: 100, height: 870),
        CGRect(x: 120, y: 0, width: 1200, height: 900),
        CGRect(x: 700, y: 400, width: 1, height: 1),
    ])
    func itKeepsClearOfTheAreaAndTheBar(area: CGRect) throws {
        let frame = try frame(nextTo: area)

        #expect(screen.insetBy(dx: 12, dy: 12).contains(frame))
        #expect(!frame.insetBy(dx: -11, dy: 0).intersects(area))
        #expect(!frame.insetBy(dx: -11, dy: -11).intersects(bar(for: area)))
        #expect(frame.minY < area.maxY && frame.maxY > area.minY)
    }

    @Test func itStaysOnTheScreenOfTheArea() throws {
        let second = CGRect(x: -1920, y: -200, width: 1920, height: 1055)
        let area = CGRect(x: -700, y: 0, width: 690, height: 600)
        let bar = ControlBarPlacement.frame(ofSize: barSize, nextTo: area, in: second)

        let frame = try #require(ScrollOverviewPlacement.frame(nextTo: area, avoiding: bar, in: second))

        #expect(second.contains(frame))
        #expect(frame.maxX == area.minX - 12)
    }

    private func bar(for area: CGRect) -> CGRect {
        ControlBarPlacement.frame(ofSize: barSize, nextTo: area, in: screen)
    }

    private func frame(nextTo area: CGRect) throws -> CGRect {
        try #require(ScrollOverviewPlacement.frame(nextTo: area, avoiding: bar(for: area), in: screen))
    }
}

struct ScrollOverviewLayoutTests {
    private let room = CGRect(x: 10, y: 30, width: 80, height: 400)

    @Test func theStripGrowsDownAtFullWidthUntilItFillsTheRoom() {
        let first = ScrollOverviewLayout.stripFrame(pictureSize: CGSize(width: 800, height: 600), in: room)
        #expect(first == CGRect(x: 10, y: 30, width: 80, height: 60))

        let filled = ScrollOverviewLayout.stripFrame(pictureSize: CGSize(width: 800, height: 4000), in: room)
        #expect(filled == room)
    }

    @Test func aLongerPictureStaysWholeAndGetsNarrowerInTheMiddle() {
        let strip = ScrollOverviewLayout.stripFrame(pictureSize: CGSize(width: 800, height: 8000), in: room)
        #expect(strip == CGRect(x: 30, y: 30, width: 40, height: 400))

        let veryLong = ScrollOverviewLayout.stripFrame(pictureSize: CGSize(width: 300, height: 15_000), in: room)
        #expect(veryLong.width == ScrollOverviewLayout.minimumStripWidth)
        #expect(veryLong.height == 400)
    }

    @Test func aNarrowAreaIsNotEnlarged() {
        let strip = ScrollOverviewLayout.stripFrame(pictureSize: CGSize(width: 20, height: 100), in: room)
        #expect(strip == CGRect(x: 40, y: 30, width: 20, height: 100))
    }

    @Test(arguments: [
        (0, 600, 0, 60),
        (1400, 2000, 140, 60),
        (1700, 2300, 170, 30),
        (-300, 300, 0, 30),
        (-900, -300, 0, 6),
    ] as [(CGFloat, CGFloat, CGFloat, CGFloat)])
    func theFrameLiesOverTheRowsInView(top: CGFloat, bottom: CGFloat, y: CGFloat, height: CGFloat) {
        let strip = CGRect(x: 10, y: 30, width: 80, height: 200)
        let position = ScrollOverviewPosition(pictureHeight: 2000, visibleTop: top, visibleBottom: bottom)

        let frame = ScrollOverviewLayout.visibleFrame(of: position, in: strip)

        #expect(frame == CGRect(x: 10, y: 30 + y, width: 80, height: height))
    }

    @Test func theFrameStaysVisibleInAVeryLongPicture() {
        let strip = CGRect(x: 10, y: 30, width: 24, height: 400)
        let position = ScrollOverviewPosition(pictureHeight: 15_000, visibleTop: 14_900, visibleBottom: 15_000)

        let frame = ScrollOverviewLayout.visibleFrame(of: position, in: strip)

        #expect(frame.height == ScrollOverviewLayout.minimumFrameHeight)
        #expect(frame.maxY == strip.maxY)
    }
}

@MainActor
struct ScrollOverviewViewTests {
    private let size = CGSize(width: 100, height: 440)

    @Test func itFollowsTheScrollingSmoothlyAndArrives() {
        let view = makeView()
        defer { view.stop() }
        view.show(overview(height: 600, visible: 0..<600), scale: 1)
        #expect(view.stripFrame == CGRect(x: 10, y: 30, width: 80, height: 60))
        #expect(view.visibleFrame == view.stripFrame)

        view.show(overview(height: 1600, visible: 1000..<1600), scale: 1)
        #expect(view.stripFrame.height == 60)
        var heights = [view.stripFrame.height]
        for _ in 0..<60 {
            view.advance(by: 1 / 60)
            heights.append(view.stripFrame.height)
            #expect(abs(view.visibleFrame.maxY - view.stripFrame.maxY) < 0.01)
        }

        #expect(heights == heights.sorted())
        #expect(heights[1] > 60 && heights[1] < 120)
        #expect(view.stripFrame == CGRect(x: 10, y: 30, width: 80, height: 160))
        #expect(view.visibleFrame == CGRect(x: 10, y: 130, width: 80, height: 60))
    }

    @Test func theFrameGoesBackUpWithTheContent() {
        let view = makeView()
        view.movesAtOnce = true
        view.show(overview(height: 3200, visible: 2600..<3200), scale: 2)
        #expect(view.visibleFrame == CGRect(x: 10, y: 160, width: 80, height: 30))

        view.show(overview(height: 3200, visible: 400..<1000), scale: 2)

        #expect(view.stripFrame.height == 160)
        #expect(view.visibleFrame == CGRect(x: 10, y: 50, width: 80, height: 30))
    }

    @Test func itNeverShowsMoreThanThePictureHas() {
        let view = makeView()
        defer { view.stop() }
        view.show(overview(height: 1600, visible: 1000..<1600), scale: 1)

        view.show(overview(height: 1500, visible: 900..<1500), scale: 1)

        #expect(view.stripFrame.height == 150)
    }

    @Test func whileTheContentIsLostTheFrameStaysWhereToGoBackTo() throws {
        let view = makeView()
        view.movesAtOnce = true
        view.show(overview(height: 1600, visible: 1000..<1600), scale: 1)
        let frame = view.visibleFrame
        let normal = edgeColors(of: frame, TestImages.pixelReader(for: try render(view)))

        view.setLost(true)
        #expect(view.visibleFrame == frame)
        let lost = TestImages.pixelReader(for: try render(view))
        #expect(edgeColors(of: frame, lost).contains { $0.red > 200 && $0.green > 150 && $0.blue < 90 })

        view.setLost(false)
        #expect(edgeColors(of: frame, TestImages.pixelReader(for: try render(view))) == normal)
    }

    @Test func thePictureIsDrawnFromTopToBottom() throws {
        let view = makeView()
        view.movesAtOnce = true
        view.show(overview(height: 2000, visible: 700..<1300), scale: 1)

        let pixel = TestImages.pixelReader(for: try render(view))

        #expect(pixel(50, 30 + 20).isClose(to: .pageRed, within: 40))
        #expect(pixel(50, 30 + 180).isClose(to: .pageBlue, within: 40))
    }

    @Test func itLetsClicksThroughAndIsSilentForVoiceOver() {
        let view = makeView()
        view.movesAtOnce = true
        view.show(overview(height: 1600, visible: 1000..<1600), scale: 1)
        let parent = NSView(frame: view.frame)
        parent.addSubview(view)

        #expect(view.hitTest(CGPoint(x: 50, y: 200)) == nil)
        #expect(NSAccessibility.unignoredChildren(from: [view]).isEmpty)
    }

    @Test func theBarIsLowBesideAnOverviewAndKeepsItsPreviewWithoutOne() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 870)

        let beside = ScrollCaptureSession.makeControls(
            nextTo: CGRect(x: 300, y: 200, width: 800, height: 500),
            in: screen
        )
        #expect(beside.overviewFrame != nil)
        #expect(beside.controls.previewSize == .zero)
        #expect(beside.controls.frame.height < 50)

        let fullWidth = ScrollCaptureSession.makeControls(
            nextTo: CGRect(x: 0, y: 200, width: 1440, height: 500),
            in: screen
        )
        let asBefore = ScrollCaptureControlPanel()
        #expect(fullWidth.overviewFrame == nil)
        #expect(fullWidth.controls.frame.size == asBefore.frame.size)
        #expect(fullWidth.controls.previewSize == asBefore.previewSize)
        #expect(fullWidth.controls.previewSize.height == ScrollCaptureControlPanel.previewHeight)
    }

    private func makeView() -> ScrollOverviewView {
        let view = ScrollOverviewView(frame: CGRect(origin: .zero, size: size), pictureWidth: 800)
        view.movesAtOnce = false
        return view
    }

    private func overview(height: Int, visible: Range<Int>) -> ScrollOverview {
        let image = TestImages.make(
            width: 80,
            height: height / 10,
            background: .pageBlue,
            patch: .pageRed,
            patchRect: CGRect(x: 0, y: 0, width: 80, height: height / 20)
        )
        return ScrollOverview(image: image, imageHeight: height, pictureHeight: height, visibleRows: visible)
    }

    private func edgeColors(of frame: CGRect, _ pixel: (Int, Int) -> TestImages.RGBA) -> [TestImages.RGBA] {
        (Int(frame.minY)..<Int(frame.maxY)).map { pixel(Int(frame.minX) - 2, $0) }
    }

    private func render(_ view: NSView) throws -> CGImage {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(view.bounds.width),
            pixelsHigh: Int(view.bounds.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try #require(rep.cgImage)
    }
}
