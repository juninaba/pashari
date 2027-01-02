import AppKit
import Testing

@testable import Pashari

@MainActor
struct TallThumbnailTests {
    nonisolated private static let tall = CGSize(width: 480, height: 3240)
    nonisolated private static let whole = CGSize(width: 480, height: 320)

    @Test(arguments: [
        (CGSize(width: 480, height: 5000), true),
        (CGSize(width: 50, height: 5000), true),
        (CGSize(width: 50, height: 162), true),
        (CGSize(width: 51, height: 160), false),
        (CGSize(width: 50, height: 110), false),
        (CGSize(width: 400, height: 800), false),
        (CGSize(width: 1728, height: 1080), false),
        (CGSize(width: 5000, height: 50), false),
        (CGSize.zero, false),
    ])
    func onlyAPreviewThatLeavesSomethingOutIsTorn(size: CGSize, isTorn: Bool) {
        #expect((ThumbnailLayout.previewedPart(of: size) != nil) == isTorn)
        #expect(ThumbnailCardView(imageSize: size).isTorn == isTorn)
    }

    @Test func aTallCardSaysHowHighTheImageIs() {
        #expect(ThumbnailCardView(imageSize: Self.tall).heightTagDisplayText == "\(3240.formatted()) pt")
        #expect(ThumbnailCardView(imageSize: Self.whole).heightTagDisplayText == nil)
        #expect(ThumbnailCardView.heightTagText(1200.5) == "\(1201.formatted()) pt")
    }

    @Test func voiceOverHearsThatACardIsTallWhileItsButtonsShow() {
        let card = ThumbnailCardView(imageSize: Self.tall)
        let whole = ThumbnailCardView(imageSize: Self.whole)

        #expect(card.previewView.isAccessibilityElement())
        #expect(card.previewView.accessibilityRole() == .image)
        #expect(card.previewView.accessibilityLabel()?.contains(3240.formatted()) == true)
        card.showsButtons = false
        #expect(!card.previewView.isAccessibilityElement())
        card.showsButtons = true
        #expect(card.previewView.isAccessibilityElement())

        #expect(!whole.previewView.isAccessibilityElement())
        whole.showsButtons = false
        whole.showsButtons = true
        #expect(!whole.previewView.isAccessibilityElement())
    }

    @Test(
        arguments: [Self.tall, CGSize(width: 50, height: 99_999)],
        [nil, .mp4, .gif] as [RecordingFormat?]
    )
    func theTagsKeepClearOfTheTearTheBadgeAndEachOther(size: CGSize, format: RecordingFormat?) throws {
        let card = ThumbnailCardView(imageSize: size, duration: format.map { _ in 3599 }, recordingFormat: format)
        let picture = ThumbnailLayout.previewFrame(inCardOf: card.frame.size)
        let badge = CGRect(x: card.bounds.maxX - 24, y: card.bounds.maxY - 15, width: 40, height: 22)

        for isConverting in [false, true] {
            card.setConvertingGIF(isConverting)
            let tags = card.tagFrames
            try #require(tags.count == (format == nil ? 1 : 2))
            for tag in tags {
                #expect(picture.contains(tag))
                #expect(tag.minY >= picture.minY + ThumbnailTear.depth)
                #expect(!tag.intersects(badge))
            }
            #expect(tags.count == 1 || !tags[0].intersects(tags[1]))
        }
    }

    @Test(arguments: [148, 149.5, 180, 190, 240] as [CGFloat])
    func theTearIsTheSameEveryTimeAndCrossesThePicture(width: CGFloat) {
        let frame = CGRect(x: 8, y: 36, width: width, height: 160)
        let edge = ThumbnailTear.edge(in: frame)

        #expect(edge == ThumbnailTear.edge(in: frame))
        #expect(edge.boundingBox.minX == frame.minX)
        #expect(edge.boundingBox.maxX == frame.maxX)
        #expect(edge.boundingBox.minY > frame.minY)
        #expect(edge.boundingBox.maxY < frame.minY + ThumbnailTear.depth)
    }

    @Test func theDraggedPictureIsTornAlongTheSameEdge() throws {
        let image = TestImages.make(width: 480, height: 320)
        let frame = CGRect(x: 0, y: 0, width: 240, height: 160)

        let torn = try #require(ThumbnailTear.torn(image, shownIn: frame, of: frame))

        #expect(torn.width == 480)
        #expect(torn.height == 320)
        #expect(TestImages.pixel(of: torn, x: 240, y: 2) == .blue)
        #expect(TestImages.pixel(of: torn, x: 240, y: 298) == .blue)
        for x in stride(from: 1, to: 480, by: 7) {
            #expect(TestImages.pixel(of: torn, x: x, y: 318).alpha == 0)
        }
    }

    @Test func theMarkFollowsWhatTheEditorCropsAway() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = ThumbnailController(storage: CaptureStorage(rootDirectory: root))
        defer { controller.cards.forEach { $0.onClose?() } }
        controller.show(Screenshot(
            image: TestImages.make(width: 480, height: 3240), scale: 1, capturedAt: Date()
        ))
        #expect(controller.cards.first?.isTorn == true)
        var opened: Screenshot?
        controller.onAnnotate = { screenshot, _ in opened = screenshot }
        controller.cards.first?.onAnnotate?()
        for _ in 0..<200 where opened == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        let model = EditorModel(screenshot: try #require(opened))

        model.crop(to: CGRect(x: 0, y: 0, width: 480, height: 300))
        controller.show(try model.flattened())
        #expect(controller.cards.first?.isTorn == false)
        #expect(controller.cards.first?.heightTagDisplayText == nil)

        model.undo()
        model.crop(to: CGRect(x: 0, y: 0, width: 400, height: 2000))
        controller.show(try model.flattened())
        #expect(controller.cards.first?.isTorn == true)
        #expect(controller.cards.first?.heightTagDisplayText == "\(2000.formatted()) pt")
    }

    @Test func aWideCaptureCroppedToANarrowColumnBecomesTall() throws {
        let model = EditorModel(screenshot: Screenshot(
            image: TestImages.make(width: 1600, height: 1000), scale: 1, capturedAt: Date()
        ))
        model.crop(to: CGRect(x: 0, y: 0, width: 200, height: 1000))

        let card = ThumbnailCardView(imageSize: try model.flattened().pointSize)

        #expect(card.isTorn)
        #expect(card.heightTagDisplayText == "\(1000.formatted()) pt")
    }

    @Test func theTearFollowsTheColourOfThePaper() throws {
        let card = ThumbnailCardView(imageSize: Self.tall)
        for (name, colors) in [
            (NSAppearance.Name.darkAqua, ThumbnailStyle.Colors.dark), (.aqua, .light), (.darkAqua, .dark),
        ] {
            card.appearance = NSAppearance(named: name)
            let tear = try #require(card.paper.sublayers?.first { $0.name == "tear" })
            let strip = try #require(tear.contents) as! CGImage
            let paper = try #require(colors.paper.components).map { UInt8(($0 * 255).rounded()) }
            let shown = TestImages.pixel(of: strip, x: strip.width / 2, y: strip.height - 2)
            #expect(shown.isClose(
                to: .init(red: paper[0], green: paper[1], blue: paper[2], alpha: 255), within: 1
            ))
        }
    }
}
