import AppKit
import Testing

@testable import Pashari

@MainActor
struct ThumbnailLayoutTests {
    @Test func largeScreenshotIsScaledDownKeepingItsProportions() {
        let size = ThumbnailLayout.previewSize(for: CGSize(width: 1728, height: 1080))

        #expect(size == CGSize(width: 240, height: 150))
    }

    @Test func tallScreenshotIsLimitedByHeight() {
        let size = ThumbnailLayout.previewSize(for: CGSize(width: 400, height: 800))

        #expect(size.height == 160)
        // 80 wide by proportion, widened to the minimum so the buttons fit.
        #expect(size.width == ThumbnailLayout.minimumPreviewSize.width)
    }

    @Test func aVeryTallScreenshotShowsItsTopInTheWidestPreview() {
        let size = CGSize(width: 480, height: 5000)

        // Whole, it would be a strip 15 points wide. Its top instead, in the
        // shape of the largest preview, 240 × 160, at half its size.
        #expect(ThumbnailLayout.previewedPart(of: size) == CGRect(x: 0, y: 0, width: 480, height: 320))
        #expect(ThumbnailLayout.previewSize(for: size) == CGSize(width: 240, height: 160))
        #expect(ThumbnailLayout.cardSize(for: size).width == 240 + 2 * ThumbnailLayout.paperBorder)
    }

    @Test func aNarrowVeryTallScreenshotShowsItsTopAtItsRealSize() {
        let size = CGSize(width: 50, height: 5000)

        #expect(ThumbnailLayout.previewedPart(of: size) == CGRect(x: 0, y: 0, width: 50, height: 160))
        // Widened to the minimum, so the buttons fit.
        #expect(ThumbnailLayout.previewSize(for: size) == CGSize(width: 148, height: 160))
    }

    @Test func aTallWindowStillShowsWhole() {
        #expect(ThumbnailLayout.previewedPart(of: CGSize(width: 400, height: 800)) == nil)
        #expect(ThumbnailLayout.previewedPart(of: CGSize(width: 1728, height: 1080)) == nil)
    }

    @Test func smallScreenshotIsNotScaledUp() {
        let size = ThumbnailLayout.previewSize(for: CGSize(width: 200, height: 100))

        #expect(size == CGSize(width: 200, height: 100))
    }

    @Test func tinyScreenshotGetsTheMinimumSize() {
        let size = ThumbnailLayout.previewSize(for: CGSize(width: 10, height: 10))

        #expect(size == ThumbnailLayout.minimumPreviewSize)
    }

    @Test func cardPutsPaperAroundThePreviewAndTheToolbarUnderIt() {
        let card = ThumbnailLayout.cardSize(for: CGSize(width: 1728, height: 1080))

        // 8 points of paper at the sides and the top, and the buttons below.
        #expect(card == CGSize(width: 256, height: 150 + 8 + ThumbnailLayout.toolbarHeight))
        #expect(
            ThumbnailLayout.previewFrame(inCardOf: card)
                == CGRect(x: 8, y: ThumbnailLayout.toolbarHeight, width: 240, height: 150)
        )
    }

    @Test func asManyCardsStayAsTheTrayHasRoomFor() {
        let sizes = Array(repeating: CGSize(width: 256, height: 204), count: 40)

        // Above the newest card and its margins 700 - 260 = 440 are left for
        // the tray: one small card, 73.4 high, and 18 strips of 20.
        let small = CGRect(x: 0, y: 0, width: 1000, height: 700)
        #expect(ThumbnailLayout.fittingCount(for: sizes, in: small) == 20)
        #expect(ThumbnailLayout.fittingCount(for: Array(sizes.prefix(3)), in: small) == 3)
        let large = CGRect(x: 0, y: 0, width: 1000, height: 2000)
        #expect(ThumbnailLayout.fittingCount(for: sizes, in: large) == ThumbnailLayout.maximumCount)
    }

    @Test func theNewestCardStaysEvenWhenNothingFits() {
        let sizes = Array(repeating: CGSize(width: 240, height: 184), count: 2)
        let tiny = CGRect(x: 0, y: 0, width: 300, height: 100)

        #expect(ThumbnailLayout.fittingCount(for: sizes, in: tiny) == 1)
    }

    @Test func theNewestCardLiesUprightInTheCornerOfThePile() {
        let area = CGRect(x: 100, y: 50, width: 1000, height: 700)
        let sizes = [CGSize(width: 256, height: 194), CGSize(width: 256, height: 120)]

        let pile = ThumbnailLayout.pilePlacements(for: sizes, in: area)

        #expect(pile.first == .init(frame: CGRect(x: 116, y: 66, width: 256, height: 194)))
        // It stays put when the pile spreads out.
        #expect(ThumbnailSpread(cardSizes: sizes, in: area)?.placement(at: 0, pulled: nil) == pile.first)
    }

    @Test func eachOlderCardShowsItsTopAboveAllCardsInFrontOfIt() {
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let newest = CGSize(width: 256, height: 194)
        let shorter = CGSize(width: 200, height: 100)
        let taller = CGSize(width: 256, height: 250)

        let pile = ThumbnailLayout.pilePlacements(for: [newest, shorter, taller, newest, newest], in: area)

        #expect(pile[1].frame.maxY == 16 + newest.height + 10)
        // A tall card stands on the newest card's baseline instead of
        // reaching below it.
        #expect(pile[2].frame.minY == 16)
        #expect(pile.allSatisfy { $0.frame.minY >= 16 })
        // Even behind the tall card, the next ones still show.
        for index in 1..<pile.count {
            let inFront = pile[..<index].map(\.frame.maxY).max() ?? 0
            #expect(pile[index].frame.maxY > inFront)
        }
        // Turned the other way from the card in front.
        for (front, back) in zip(pile.dropFirst(), pile.dropFirst(2)) {
            #expect(front.angle * back.angle < 0)
        }
        #expect(pile.dropFirst().allSatisfy { abs($0.angle) <= 6 * .pi / 180 })
    }

    @Test func aSmallCardBehindALargeOneStillShows() {
        let small = CGSize(width: 164, height: 92)
        let large = CGSize(width: 256, height: 204)

        let pile = ThumbnailLayout.pilePlacements(
            for: [small, large, small],
            in: CGRect(x: 0, y: 0, width: 1000, height: 800)
        )

        #expect(pile[2].frame.maxY > pile[1].frame.maxY)
    }

    @Test func aPileOfManyCardsIsNoHigherThanOneOfFive() {
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let sizes = Array(repeating: CGSize(width: 256, height: 204), count: 12)

        let pile = ThumbnailLayout.pilePlacements(for: sizes, in: area)

        #expect(pile.map(\.isHidden) == Array(repeating: false, count: 5) + Array(repeating: true, count: 7))
        #expect(pile.map(\.frame.maxY).max() == pile[4].frame.maxY)
    }

    @Test func aspectFitCentresThePicture() {
        let fitted = ThumbnailPreviewView.aspectFit(
            CGSize(width: 400, height: 100),
            in: CGRect(x: 0, y: 0, width: 200, height: 200)
        )

        #expect(fitted == CGRect(x: 0, y: 75, width: 200, height: 50))
    }
}

struct ThumbnailSpreadTests {
    private nonisolated static let areas = [
        CGRect(x: 0, y: 0, width: 1280, height: 640),
        CGRect(x: -1920, y: 70, width: 1920, height: 985),
        CGRect(x: 0, y: 0, width: 3840, height: 2135),
    ]

    /// Cards of all shapes, as many as `area` has room for.
    private func sizes(_ count: Int, in area: CGRect) -> [CGSize] {
        let shapes = [
            CGSize(width: 256, height: 204), CGSize(width: 164, height: 92),
            CGSize(width: 164, height: 204), CGSize(width: 256, height: 100),
        ]
        let sizes = (0..<count).map { shapes[$0 % shapes.count] }
        return Array(sizes.prefix(ThumbnailLayout.fittingCount(for: sizes, in: area)))
    }

    @Test(arguments: areas, [2, 3, 5, 9, 24])
    func everyCardStaysOnScreenWhicheverIsOut(area: CGRect, count: Int) throws {
        let sizes = sizes(count, in: area)
        let spread = try #require(ThumbnailSpread(cardSizes: sizes, in: area))

        #expect(area.contains(spread.tray))
        for pulled in 1..<sizes.count {
            let out = spread.pulledFrame(at: pulled)
            #expect(area.contains(out))
            // Beside the tray and above the newest card, so it hides neither.
            #expect(out.minX > spread.trayReach.maxX)
            #expect(out.minY > spread.front.maxY)
            for index in sizes.indices where index != 0 && index != pulled {
                let tile = spread.placement(at: index, pulled: pulled).scaledFrame
                #expect(tile.minX >= spread.tray.minX && tile.maxX <= spread.trayReach.maxX)
                #expect(tile.maxY <= spread.tray.maxY)
                if index == 1 { #expect(tile.minY >= spread.tray.minY) }
            }
        }
    }

    @Test(arguments: areas, [2, 3, 5, 9, 24])
    func goingUpTheTrayReachesEveryCardInTurn(area: CGRect, count: Int) throws {
        let sizes = sizes(count, in: area)
        let spread = try #require(ThumbnailSpread(cardSizes: sizes, in: area))

        var reached: [Int] = []
        for y in stride(from: spread.tray.minY, through: spread.tray.maxY, by: 1) {
            // Along the very edge of the screen, too.
            let index = try #require(spread.index(at: CGPoint(x: area.minX, y: y)))
            #expect(spread.index(at: CGPoint(x: spread.tray.midX, y: y)) == index)
            if reached.last != index { reached.append(index) }
        }
        #expect(reached == Array(1..<sizes.count))
        for index in 1..<sizes.count {
            #expect(spread.index(at: CGPoint(x: spread.tray.midX, y: spread.stripMiddle(at: index))) == index)
        }
        #expect(spread.index(at: CGPoint(x: spread.front.midX, y: spread.front.midY)) == nil)
    }

    @Test func theButtonsOfTheCardThatIsOutAreStraightToTheRight() throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let spread = try #require(ThumbnailSpread(cardSizes: sizes(8, in: area), in: area))

        for index in 1..<5 {
            let out = spread.pulledFrame(at: index)
            let buttons = CGRect(x: out.minX, y: out.minY, width: out.width, height: ThumbnailLayout.toolbarHeight)
            #expect(buttons.contains(CGPoint(x: out.midX, y: spread.stripMiddle(at: index))))
        }
    }

    @Test func theNeighboursOfTheCardThatIsOutSwellAndKeepTheirTops() throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let sizes = Array(repeating: CGSize(width: 256, height: 204), count: 10)
        let spread = try #require(ThumbnailSpread(cardSizes: sizes, in: area))
        let atRest = (1..<10).map { spread.placement(at: $0, pulled: nil) }
        let wave = (1..<10).map { spread.placement(at: $0, pulled: 5) }

        #expect(Set(atRest.map(\.scale)).count == 1)
        #expect(wave[3].scale > wave[2].scale)
        #expect(wave[2].scale > wave[1].scale)
        #expect(wave[1].scale > wave[0].scale)
        #expect(wave[3].scale == wave[5].scale)
        #expect(wave[4].scale == 1)
        for (before, after) in zip(atRest, wave) where after.scale < 1 {
            #expect(abs(before.scaledFrame.maxY - after.scaledFrame.maxY) < 0.001)
            #expect(abs(before.scaledFrame.minX - after.scaledFrame.minX) < 0.001)
        }
    }

    @Test func movingRightIsToldFromMovingAlongTheTray() {
        let start = CGPoint(x: 50, y: 400)
        #expect(ThumbnailSpread.isHeadingRight(from: start, to: CGPoint(x: 60, y: 400)))
        #expect(ThumbnailSpread.isHeadingRight(from: start, to: CGPoint(x: 60, y: 412)))
        #expect(!ThumbnailSpread.isHeadingRight(from: start, to: CGPoint(x: 52, y: 412)))
        #expect(!ThumbnailSpread.isHeadingRight(from: start, to: CGPoint(x: 40, y: 400)))
        #expect(!ThumbnailSpread.isHeadingRight(from: start, to: start))
    }
}

@MainActor
struct ThumbnailControllerTests {
    @Test func pinningTransfersTheCaptureAndItsWorkingFile() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = CaptureStorage(rootDirectory: root)
        let controller = ThumbnailController(storage: storage)
        let screen = try #require(NSScreen.underMouse ?? NSScreen.main)
        let displayID = try #require(screen.displayID)
        let screenshot = makeScreenshot()
        let capture = PendingCapture(screenshot: screenshot, storage: storage)
        controller.show(capture, onDisplay: displayID)
        let card = try #require(controller.cards.first)
        let pinLabel = String(localized: "Pin to Screen")
        let pinButton = try #require(card.subviews.flatMap(\.subviews)
            .compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == pinLabel })
        var pinned: PendingCapture?
        controller.onPin = { result, display in
            #expect(display == displayID)
            #expect(!controller.hasPendingCaptures)
            pinned = result
        }
        defer { controller.onPin = nil }

        // A click can arrive before the PNG is ready.
        pinButton.performClick(nil)

        let result = try #require(pinned)
        #expect(result === capture)
        let file = try await result.file()
        #expect(file.data == (try await ScreenshotWriter.pngData(for: screenshot)))
        #expect(FileManager.default.fileExists(atPath: file.url.path))
    }

    @Test func closingImmediatelyAfterSaveWaitsForTheCaptureToBeDelivered() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appending(path: "saved")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        var errors = 0
        let controller = ThumbnailController(
            storage: CaptureStorage(rootDirectory: root.appending(path: "working")),
            saveDirectory: { destination },
            showError: { _, _ in errors += 1 }
        )
        let screenshot = makeScreenshot()
        controller.show(screenshot)
        let card = try #require(controller.cards.first)
        defer { card.onClose?() }
        let buttons = card.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }
        try #require(buttons.count == 5)
        controller.onPin = { _, _ in Issue.record("Pin was called during Save") }

        // These actions run before the preparation or delivery task can finish.
        card.onSave?()
        card.onClose?()
        card.onPin?()
        #expect(controller.pendingCount == 1)
        #expect(buttons.allSatisfy { !$0.isEnabled })
        #expect(card.previewView.fileURL?() == nil)

        for _ in 0..<200 where controller.hasPendingCaptures && errors == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(errors == 0)
        #expect(!controller.hasPendingCaptures)
        let saved = destination.appending(path: ScreenshotWriter.fileName(capturedAt: screenshot.capturedAt))
        let expected = try await ScreenshotWriter.pngData(for: screenshot)
        #expect(try Data(contentsOf: saved) == expected)

        let feedback = try #require(card.subviews.compactMap { $0 as? NSVisualEffectView }.first)
        let label = try #require(feedback.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(label.stringValue == String(localized: "Saved"))
        #expect(feedback.subviews.count == 1)
        #expect(feedback.frame == card.bounds.insetBy(dx: 3, dy: 3))
        #expect(abs(label.frame.midX - feedback.bounds.midX) < 1)
        #expect(abs(label.frame.midY - feedback.bounds.midY) < 1)
    }

    @Test func completingACardFromThePileKeepsItsFeedbackWhenAnotherCaptureIsCopied() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let destination = root.appending(path: "saved")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let controller = ThumbnailController(
            storage: CaptureStorage(rootDirectory: root.appending(path: "working")),
            saveDirectory: { destination },
            showError: { error, _ in Issue.record(error) },
            pasteboard: pasteboard
        )
        let screenshot = makeScreenshot()
        controller.show(screenshot)
        let saving = try #require(controller.cards.first)
        controller.show(makeScreenshot())
        let stack = try #require(saving.superview as? ThumbnailStackView)
        stack.setSpread(true)
        saving.onSave?()
        stack.setSpread(false)
        #expect(!stack.isSpread)
        for _ in 0..<200 where controller.pendingCount == 2 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(stack.isSpread)
        #expect(saving.showsFeedback)

        controller.show(screenshot)
        let card = try #require(controller.cards.first)
        card.onCopy?()
        for _ in 0..<200 where controller.pendingCount == 2 {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(controller.pendingCount == 1)
        #expect(saving.superview === stack)
        #expect(card.superview === stack)
        #expect(stack.isSpread)
        #expect(pasteboard.data(forType: .png) == (try await ScreenshotWriter.pngData(for: screenshot)))
        let feedback = try #require(card.subviews.compactMap { $0 as? NSVisualEffectView }.first)
        #expect(feedback.subviews.compactMap { ($0 as? NSTextField)?.stringValue } == [String(localized: "Copied")])
    }

    @Test func aCompletedCardDismissesPromptlyAfterShowingFeedback() async throws {
        #expect(ThumbnailController.feedbackDuration == .milliseconds(800))
        #expect(TextCaptureFeedback.duration == .seconds(2))

        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let controller = ThumbnailController(
            storage: CaptureStorage(rootDirectory: root.appending(path: "working")),
            showError: { error, _ in Issue.record(error) },
            pasteboard: pasteboard
        )
        controller.show(makeScreenshot())
        let card = try #require(controller.cards.first)
        defer { card.onClose?() }

        card.onCopy?()
        for _ in 0..<200 where controller.hasPendingCaptures {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(card.showsFeedback)
        #expect(!card.isLeaving)

        let shown = ContinuousClock.now
        while !card.isLeaving, shown.duration(to: .now) < .milliseconds(1500) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(card.isLeaving)
    }

    @Test func fadingOutACompletedCardKeepsItsFeedbackVisible() async throws {
        let panel = ThumbnailPanel()
        defer { panel.close() }
        let card = ThumbnailCardView(imageSize: CGSize(width: 200, height: 120))
        card.show(TestImages.make(width: 200, height: 120))
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        panel.stackView.show([card], pendingCount: 1, in: area)
        card.showFeedback(CaptureFeedbackView(message: String(localized: "Copied")))
        panel.stackView.show([card], pendingCount: 0, in: area)

        let feedback = try #require(card.subviews.compactMap { $0 as? NSVisualEffectView }.first)
        let cardLayer = try #require(card.layer)
        let initialFrame = cardLayer.frame

        panel.stackView.dismiss(card)

        #expect(card.isLeaving)
        #expect(!feedback.isHidden)
        #expect(cardLayer.opacity == 0)
        #expect(card.paper.opacity == 1)
        if !ThumbnailMotion.isReduced {
            #expect(cardLayer.animationKeys()?.isEmpty == false)
            #expect(abs(cardLayer.frame.midX - initialFrame.midX) < 0.01)
            #expect(abs(cardLayer.frame.midY - initialFrame.midY) < 0.01)
            #expect(abs(cardLayer.frame.width - initialFrame.width * 0.85) < 0.01)
            #expect(abs(cardLayer.frame.height - initialFrame.height * 0.85) < 0.01)
        }
        for _ in 0..<100 where card.superview != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(card.superview == nil)
        #expect(!panel.isVisible)
    }

    @Test func aFailedSaveReenablesActionsAndKeepsTheCapture() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appending(path: "not-a-directory")
        try Data().write(to: destination)
        var errors = 0
        let controller = ThumbnailController(
            storage: CaptureStorage(rootDirectory: root.appending(path: "working")),
            saveDirectory: { destination },
            showError: { _, _ in errors += 1 }
        )
        controller.show(makeScreenshot())
        let card = try #require(controller.cards.first)
        defer { card.onClose?() }
        card.onSave?()
        card.onClose?()

        for _ in 0..<200 where errors == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(errors == 1)
        #expect(controller.pendingCount == 1)
        #expect(!card.subviews.contains { $0 is NSVisualEffectView })
        let buttons = card.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }
        #expect(buttons.allSatisfy { $0.isEnabled })
        let file = try #require(card.previewView.fileURL?())
        #expect(FileManager.default.fileExists(atPath: file.path))
        card.onClose?()
        #expect(!controller.hasPendingCaptures)
    }

    @Test func overflowCapturesKeepTheirFilesAndReturnWhenThereIsRoom() async throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        #expect(!controller.hasPendingCaptures)

        controller.show(makeScreenshot())
        weak var oldCard: ThumbnailCardView?
        let file: URL
        do {
            let card = try #require(controller.cards.first)
            oldCard = card
            for _ in 0..<100 where card.previewView.fileURL?() == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            file = try #require(card.previewView.fileURL?())
        }

        for _ in 0...ThumbnailLayout.maximumCount {
            controller.show(makeScreenshot())
        }
        #expect(controller.pendingCount == ThumbnailLayout.maximumCount + 2)
        #expect(controller.cards.count <= ThumbnailLayout.maximumCount)
        #expect(controller.hasPendingCaptures)

        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        // AppKit may hold on to the view briefly, but it must leave the
        // window when its capture leaves the visible stack.
        if let oldCard {
            #expect(oldCard.superview == nil)
        }
        #expect(controller.pendingCount == ThumbnailLayout.maximumCount + 2)
        #expect(FileManager.default.fileExists(atPath: file.path))

        while controller.pendingCount > 1 {
            close(try #require(controller.cards.first))
        }
        let restoredCard = try #require(controller.cards.first)
        #expect(restoredCard.window?.isVisible == true)
        #expect(controller.cards.count == 1)
        #expect(restoredCard.previewView.fileURL?() == file)
        for _ in 0..<100 where !restoredCard.hasPicture {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(restoredCard.hasPicture)
        #expect(FileManager.default.fileExists(atPath: file.path))

        var annotated: Screenshot?
        controller.onAnnotate = { screenshot, removingBackground in
            #expect(!removingBackground)
            annotated = screenshot
        }
        restoredCard.onAnnotate?()
        for _ in 0..<100 where annotated == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let screenshot = try #require(annotated)
        #expect(screenshot.image.width == 200)
        #expect(screenshot.image.height == 120)
        #expect(screenshot.scale == 2)
        #expect(TestImages.pixel(of: screenshot.image, x: 20, y: 20) == .blue)
        #expect(!controller.hasPendingCaptures)
    }

    @Test func aThumbnailForADisplayThatIsGoneMovesToTheScreenInUse() throws {
        let controller = ThumbnailController()
        // No screen has this ID, as if its display had just been unplugged.
        controller.show(makeScreenshot(), onDisplay: 0xDEAD_BEEF)
        let card = try #require(controller.cards.first)
        defer { close(card) }

        let screen = try #require(NSScreen.underMouse ?? NSScreen.main ?? NSScreen.screens.first)
        let expected = ThumbnailLayout.frontFrame(for: card.frame.size, in: screen.visibleFrame)
        #expect(card.window?.convertToScreen(card.frame) == expected)
    }

    @Test func thumbnailDisplayPrefersTheCapturedScreenAndNeverDropsWithoutFallback() {
        let bottom = (displayID: CGDirectDisplayID(1), frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let top = (displayID: CGDirectDisplayID(2), frame: CGRect(x: 0, y: 900, width: 1440, height: 900))
        let screens = [bottom, top]

        // Area capture on the second display stays there even if the pointer moved.
        #expect(
            ThumbnailController.displayID(
                for: CGRect(x: 100, y: 1100, width: 300, height: 200),
                in: screens,
                fallbackDisplayID: bottom.displayID
            ) == top.displayID
        )
        // A tall scroll capture that starts on the top display and extends below it stays on the top display.
        #expect(
            ThumbnailController.displayID(
                for: CGRect(x: 100, y: 100, width: 300, height: 1500),
                in: screens,
                fallbackDisplayID: bottom.displayID
            ) == top.displayID
        )
        // A window whose top edge extends off-screen still matches by largest overlap.
        #expect(
            ThumbnailController.displayID(
                for: CGRect(x: 100, y: 1600, width: 300, height: 300),
                in: screens,
                fallbackDisplayID: bottom.displayID
            ) == top.displayID
        )
        // Without a capture frame or pointer/main fallback, fall back to the first connected display, then main display ID.
        #expect(ThumbnailController.displayID(for: nil, in: screens, fallbackDisplayID: nil) == bottom.displayID)
        #expect(ThumbnailController.displayID(for: nil, in: [], fallbackDisplayID: nil) == CGMainDisplayID())
    }

    @Test func closingTheLastThumbnailDiscardsItsPanelAndArrivingDuringFadeOutKeepsItOpen() async throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }

        controller.show(makeScreenshot())
        let firstCard = try #require(controller.cards.first)
        let firstPanel = try #require(firstCard.window)
        close(firstCard)
        for _ in 0..<100 where firstPanel.isVisible {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!firstPanel.isVisible)

        controller.show(makeScreenshot())
        let secondCard = try #require(controller.cards.first)
        let secondPanel = try #require(secondCard.window)
        #expect(secondPanel !== firstPanel)
        #expect(secondPanel.isVisible)

        close(secondCard)
        controller.show(makeScreenshot())
        let thirdCard = try #require(controller.cards.first)
        if !ThumbnailMotion.isReduced {
            #expect(thirdCard.window === secondPanel)
        }
        for _ in 0..<100 where secondCard.superview != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(secondCard.superview == nil)
        #expect(thirdCard.superview != nil)
        if !ThumbnailMotion.isReduced {
            #expect(thirdCard.window === secondPanel)
        }
        #expect(thirdCard.window?.isVisible == true)
        #expect(controller.cards.count == 1)
    }

    @Test func aDroppedThumbnailKeepsItsFullSizePNGUntilANormalQuit() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let legacy = root.appending(path: UUID().uuidString).appending(path: UUID().uuidString)
        try manager.createDirectory(at: legacy, withIntermediateDirectories: true)
        let screenshot = makeScreenshot()
        let file = legacy.appending(path: ScreenshotWriter.fileName(capturedAt: screenshot.capturedAt))
        let png = try await ScreenshotWriter.pngData(for: screenshot)
        try png.write(to: file)

        let dragURL: URL
        do {
            let storage = CaptureStorage(rootDirectory: root)
            let controller = ThumbnailController(storage: storage)
            try storage.withInterruptedFiles(includeLegacy: { true }) { try controller.restore($0) }
            let card = try #require(controller.cards.first)
            defer { card.onClose?() }
            dragURL = try #require(card.previewView.fileURL?())

            #expect(dragURL.lastPathComponent == file.lastPathComponent)
            card.previewView.onDrop?()
            #expect(!controller.hasPendingCaptures)
        }

        // The app was interrupted after handing off the URL.
        let next = CaptureStorage(rootDirectory: root)
        try next.withInterruptedFiles(includeLegacy: { true }) { #expect($0.isEmpty) }
        #expect(try Data(contentsOf: dragURL) == png)
        next.removeFiles()
        #expect(!manager.fileExists(atPath: dragURL.deletingLastPathComponent().deletingLastPathComponent().path))
    }

    @Test func thumbnailsAreLaidOutAgainWhenDisplaysChange() async throws {
        let controller = ThumbnailController()
        controller.show(makeScreenshot())
        let card = try #require(controller.cards.first)
        defer { close(card) }
        let panel = try #require(card.window)
        let home = panel.frame
        // Far from any screen, where a layout for a display that is gone
        // would leave it.
        panel.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))

        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        for _ in 0..<100 where panel.frame != home {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(panel.frame == home)
    }

    @Test func olderCapturesPileUpBehindTheNewestWithItsCount() throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        controller.show(makeScreenshot())
        controller.show(makeScreenshot())
        controller.show(makeScreenshot())
        let cards = controller.cards
        try #require(cards.count == 3)
        let stack = try #require(cards[0].superview as? ThumbnailStackView)
        let panel = try #require(stack.window)
        let screen = try #require(NSScreen.underMouse ?? NSScreen.main)

        let pile = ThumbnailLayout.pilePlacements(for: cards.map(\.frame.size), in: screen.visibleFrame)
        #expect(cards.map { panel.convertToScreen($0.frame) } == pile.map(\.frame))
        for (card, placement) in zip(cards, pile) {
            let angle = atan2(card.paper.transform.m12, card.paper.transform.m11)
            #expect(abs(angle - placement.angle) < 1e-9)
        }
        #expect(cards.map(\.badgeCount) == [3, nil, nil])
        // The newest lies on top.
        #expect(stack.subviews.last === cards[0])
        // All three fit in the window, both piled up and spread out.
        let spread = try #require(ThumbnailSpread(cardSizes: cards.map(\.frame.size), in: screen.visibleFrame))
        #expect((pile.map(\.frame) + [spread.bounds]).allSatisfy { panel.frame.contains($0) })
    }

    @Test func restingThePointerOnThePileSpreadsItOutAndLeavingPilesItUpAgain() async throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        controller.show(makeScreenshot())
        controller.show(makeScreenshot())
        let cards = controller.cards
        let stack = try #require(cards[0].superview as? ThumbnailStackView)
        let panel = try #require(stack.window)
        let screen = try #require(NSScreen.underMouse ?? NSScreen.main)
        let spread = try #require(ThumbnailSpread(cardSizes: cards.map(\.frame.size), in: screen.visibleFrame))
        // AppKit asks the view to look at the pointer again now and then.
        // The real one is elsewhere: tests leave it alone.
        var pointer = CGPoint(x: spread.front.midX, y: spread.front.midY)
        stack.pointerLocation = { pointer }

        stack.mouseEntered(with: try enterExitEvent(.mouseEntered))
        #expect(!stack.isSpread)
        for _ in 0..<50 where !stack.isSpread {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(stack.isSpread)
        // The newest card has not moved; nothing is out of the tray yet.
        #expect(panel.convertToScreen(cards[0].frame) == spread.front)
        #expect(CATransform3DIsIdentity(cards[0].paper.transform))
        #expect(stack.pulledCard == nil)
        let inTray = spread.placement(at: 1, pulled: nil)
        #expect(panel.convertToScreen(cards[1].frame) == inTray.frame)
        #expect(abs(cards[1].paper.transform.m11 - inTray.scale) < 1e-9)
        #expect(cards[0].badgeCount == nil)

        pointer = CGPoint(x: screen.frame.maxX - 1, y: screen.frame.maxY - 1)
        stack.mouseExited(with: try enterExitEvent(.mouseExited))
        for _ in 0..<100 where stack.isSpread {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!stack.isSpread)
        #expect(cards[0].badgeCount == 2)
    }

    @Test func aClickGoesToTheCardShownUnderThePointerWhileCardsMove() throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        for _ in 0..<3 {
            controller.show(makeScreenshot())
        }
        let cards = controller.cards
        let stack = try #require(cards[0].superview as? ThumbnailStackView)
        let panel = try #require(stack.window)
        let middle = cards[1]
        try pull(1, outOf: stack)
        settle(cards)
        let middleClose = try closeButton(of: middle)
        let closeFrame = middleClose.convert(middleClose.bounds, to: nil)
        let click = CGPoint(x: closeFrame.midX, y: closeFrame.midY)
        let target = try #require(stack.superview).convert(click, from: nil)
        #expect(stack.hitTest(target) === middleClose)
        let settled = middle.frame

        // Closing the newest card sends the one that is out to its place:
        // the views jump there at once, the photo glides there. Hold it where
        // it started, whatever the motion settings.
        close(cards[0])
        #expect(middle.frame != settled)
        middle.paper.removeAllAnimations()
        CALayer.withoutAnimation {
            middle.paper.transform = CATransform3DMakeTranslation(
                settled.minX - middle.frame.minX,
                settled.minY - middle.frame.minY,
                0
            )
        }
        CATransaction.flush()
        #expect(stack.hitTest(target) === middleClose)

        // A whole click there closes the middle card, the one shown there.
        // The button follows the mouse until it goes up. (A posted event gets
        // a wrong position in its window; without one it keeps its place on
        // the screen.)
        NSApp.postEvent(try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: panel.convertPoint(toScreen: click),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        )), atStart: false)
        panel.sendEvent(try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: click,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )))
        #expect(!controller.cards.contains { $0 === middle })
        #expect(controller.cards.contains { $0 === cards[2] })
    }

    @Test func aClickOnAnOlderCardInThePileSpreadsItInsteadOfActing() throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        // A wider card first, then a narrower one in front of it: a sliver of
        // the older card's Close sticks out, its icon hidden.
        controller.show(Screenshot(image: TestImages.make(width: 480, height: 300), scale: 2, capturedAt: Date()))
        controller.show(Screenshot(image: TestImages.make(width: 448, height: 280), scale: 2, capturedAt: Date()))
        let cards = controller.cards
        let front = cards[0]
        let behind = cards[1]
        let stack = try #require(front.superview as? ThumbnailStackView)
        let panel = try #require(stack.window)
        stack.pointerLocation = { CGPoint(x: -10_000, y: -10_000) }
        cards.forEach { $0.paper.removeAllAnimations() }
        CALayer.withoutAnimation { behind.paper.transform = CATransform3DIdentity }
        CATransaction.flush()
        let behindClose = try #require(
            behind.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }.last
        )
        let sliver = CGPoint(x: front.frame.maxX + 4, y: front.frame.minY + 20)
        try #require(behindClose.convert(behindClose.bounds, to: stack).contains(sliver))
        let click = stack.convert(sliver, to: nil)

        NSApp.postEvent(try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: panel.convertPoint(toScreen: click),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        )), atStart: false)
        panel.sendEvent(try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: click,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )))

        #expect(controller.cards.contains { $0 === behind })
        #expect(stack.isSpread)
        // Nothing followed the mouse, so its mouse-up is still waiting.
        _ = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true)
    }

    @Test func releasingAButtonWhereAnotherCardCoversItDoesNothing() throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        controller.show(makeScreenshot())
        controller.show(makeScreenshot())
        let cards = controller.cards
        let newer = cards[0]
        let older = cards[1]
        let stack = try #require(newer.superview as? ThumbnailStackView)
        let panel = try #require(stack.window)
        try pull(1, outOf: stack)
        settle(cards)
        // The older card, still gliding out of the tray, covers the upper
        // half of the newer one's Close.
        let newerClose = try closeButton(of: newer)
        let closeFrame = newerClose.convert(newerClose.bounds, to: stack)
        CALayer.withoutAnimation {
            older.paper.transform = CATransform3DMakeTranslation(
                closeFrame.midX - older.frame.midX,
                closeFrame.midY - older.frame.minY,
                0
            )
        }
        CATransaction.flush()
        let pressed = stack.convert(CGPoint(x: closeFrame.midX, y: closeFrame.midY - 8), to: nil)
        let released = stack.convert(CGPoint(x: closeFrame.midX, y: closeFrame.midY + 8), to: nil)
        #expect(stack.hitTest(try #require(stack.superview).convert(pressed, from: nil)) === newerClose)

        // Pressed where it shows, let go over the older card.
        NSApp.postEvent(try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: panel.convertPoint(toScreen: released),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        )), atStart: false)
        panel.sendEvent(try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: pressed,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )))

        #expect(controller.cards.contains { $0 === older })
        #expect(controller.cards.contains { $0 === newer })
    }

    @Test func theWindowMakesRoomForCardsStillGlidingToTheirPlaces() throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        controller.show(makeScreenshot())
        controller.show(makeScreenshot())
        let cards = controller.cards
        let stack = try #require(cards[0].superview as? ThumbnailStackView)
        let panel = try #require(stack.window)
        let newest = panel.convertToScreen(cards[0].frame)
        stack.pointerLocation = { CGPoint(x: newest.midX, y: newest.midY) }
        stack.setSpread(true)
        cards.forEach { $0.paper.removeAllAnimations() }
        // The top card shows well above its place, as if still on its way
        // down after a card below it closed.
        CALayer.withoutAnimation { cards[1].paper.transform = CATransform3DMakeTranslation(0, 60, 0) }
        CATransaction.flush()

        // Lays the cards out again, the window with them.
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)

        #expect(panel.frame.contains(panel.convertToScreen(cards[1].shownFrame)))
    }

    @Test func theSecondClickOfADoubleClickDoesNotReachTheNextCard() throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        controller.show(makeScreenshot())
        controller.show(makeScreenshot())
        let cards = controller.cards
        let stack = try #require(cards[0].superview as? ThumbnailStackView)
        let panel = try #require(stack.window)
        stack.pointerLocation = { CGPoint(x: -10_000, y: -10_000) }
        cards.forEach { $0.paper.removeAllAnimations() }
        CATransaction.flush()
        let frontClose = try #require(
            cards[0].subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }.last
        )
        let closeFrame = frontClose.convert(frontClose.bounds, to: nil)
        let point = CGPoint(x: closeFrame.midX, y: closeFrame.midY)
        func mouse(_ type: NSEvent.EventType, clickCount: Int) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type,
                location: type == .leftMouseUp ? panel.convertPoint(toScreen: point) : point,
                modifierFlags: [],
                timestamp: 0,
                // A posted event gets a wrong position in its window; without
                // one it keeps its place on the screen.
                windowNumber: type == .leftMouseUp ? 0 : panel.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: clickCount,
                pressure: type == .leftMouseUp ? 0 : 1
            ))
        }

        NSApp.postEvent(try mouse(.leftMouseUp, clickCount: 1), atStart: false)
        panel.sendEvent(try mouse(.leftMouseDown, clickCount: 1))
        #expect(!controller.cards.contains { $0 === cards[0] })
        // The next card comes to the front, its Close where the first one's
        // was. The second click of a double-click goes to the button there
        // once the first card has gone.
        cards[1].paper.removeAllAnimations()
        CALayer.withoutAnimation { cards[1].paper.transform = CATransform3DIdentity }
        CATransaction.flush()
        let target = try #require(stack.superview).convert(point, from: nil)
        let nextClose = try #require(stack.hitTest(target) as? ThumbnailButton)
        #expect(nextClose !== frontClose)
        NSApp.postEvent(try mouse(.leftMouseUp, clickCount: 2), atStart: false)
        nextClose.mouseDown(with: try mouse(.leftMouseDown, clickCount: 2))

        #expect(controller.cards.contains { $0 === cards[1] })
        // The ignored click's mouse-up is still waiting.
        _ = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true)
    }

    @Test func aDragThatEndsWithoutADropPilesTheCardsUpOnceThePointerIsAway() async throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        controller.show(makeScreenshot())
        controller.show(makeScreenshot())
        let cards = controller.cards
        let stack = try #require(cards[0].superview as? ThumbnailStackView)
        let panel = try #require(stack.window)
        let newest = panel.convertToScreen(cards[0].frame)
        stack.pointerLocation = { CGPoint(x: newest.midX, y: newest.midY) }
        stack.setSpread(true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(stack.isSpread)

        // The pointer left during a drag, which sends no exit, and the drag
        // ended without a drop.
        stack.pointerLocation = { CGPoint(x: -10_000, y: -10_000) }
        cards[0].previewView.dragDidEnd(operation: [])
        for _ in 0..<100 where stack.isSpread {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(!stack.isSpread)
        #expect(controller.cards.count == 2)
    }

    @Test func theSmallestScreenshotCardHasFiveLabeledButtonsWithRoomToClick() {
        let card = ThumbnailCardView(imageSize: CGSize(width: 10, height: 10))
        let buttons = card.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }

        let labels = [
            String(localized: "Copy"), String(localized: "Save"), String(localized: "Annotate"),
            String(localized: "Pin to Screen"), String(localized: "Close"),
        ]
        #expect(buttons.map { $0.accessibilityLabel() } == labels)
        #expect(buttons.map(\.toolTip) == labels)
        #expect(buttons.first?.frame.minX == 0)
        #expect(buttons.last?.frame.maxX == card.bounds.width)
        for button in buttons {
            #expect(button.frame.width >= 28)
            #expect(button.frame.height >= 28)
            #expect(button.look.superlayer === card.paper)
            #expect(button.look.sublayers?.contains { $0.contents != nil } == true)
        }
    }

    @Test func cardsTurnDarkInDarkModeAndLightAgain() throws {
        let panel = ThumbnailPanel()
        panel.appearance = NSAppearance(named: .aqua)
        let card = ThumbnailCardView(imageSize: CGSize(width: 400, height: 300))
        panel.stackView.addSubview(card)
        let icons = {
            card.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }
                .compactMap { $0.look.sublayers?.lazy.compactMap(\.contents).first }
                .map { ObjectIdentifier($0 as AnyObject) }
        }
        let lightIcons = icons()
        try #require(lightIcons.count == 5)
        #expect(card.paper.backgroundColor == ThumbnailStyle.Colors.light.paper)

        panel.appearance = NSAppearance(named: .darkAqua)
        #expect(card.paper.backgroundColor == ThumbnailStyle.Colors.dark.paper)
        #expect(card.paper.borderColor == ThumbnailStyle.Colors.dark.edge)
        let darkIcons = icons()
        #expect(darkIcons.count == 5)
        #expect(Set(darkIcons).isDisjoint(with: lightIcons))

        panel.appearance = NSAppearance(named: .aqua)
        #expect(card.paper.backgroundColor == ThumbnailStyle.Colors.light.paper)
        #expect(icons() == lightIcons)
    }

    @Test func screenshotContextMenuListsCopyTextAndIsReachableFromCardSubviews() throws {
        let card = ThumbnailCardView(imageSize: CGSize(width: 400, height: 300))
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ))
        let expectedTitles = [
            String(localized: "Copy"),
            String(localized: "Copy Text"),
            String(localized: "Save"),
            String(localized: "Annotate"),
            String(localized: "Remove Background"),
            String(localized: "Pin to Screen"),
            "",
            String(localized: "Close"),
        ]
        let button = try #require(card.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }.first)
        for view in [card as NSView, card.previewView, button] {
            let menu = try #require(view.menu(for: event))
            #expect(menu.items.map(\.title) == expectedTitles)
            #expect(menu.items[6].isSeparatorItem)
            #expect(menu.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.isEnabled })
        }

        card.setActionsEnabled(false)
        let disabledMenu = try #require(card.menu(for: event))
        #expect(disabledMenu.items.filter { !$0.isSeparatorItem }.allSatisfy { !$0.isEnabled })

        card.showFeedback(CaptureFeedbackView(message: String(localized: "Copied")))
        #expect(card.menu(for: event) == nil)
    }

    @Test func copyingTextFromAThumbnailCopiesPlainTextAndKeepsTheThumbnailOpen() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        try Clipboard.copy(pngData: Data([0]), to: pasteboard)

        var feedback: [TextCaptureFeedback] = []
        var recognitionCalls = 0
        var recognizedSize: CGSize?
        var resumeRecognition: CheckedContinuation<String?, Error>?
        var finished = false

        let controller = ThumbnailController(
            storage: CaptureStorage(rootDirectory: root.appending(path: "working")),
            showError: { error, _ in Issue.record(error) },
            pasteboard: pasteboard,
            recognizeText: { image in
                recognitionCalls += 1
                recognizedSize = CGSize(width: image.width, height: image.height)
                guard !finished else { return nil }
                return try await withCheckedThrowingContinuation { continuation in
                    resumeRecognition = continuation
                }
            },
            showTextFeedback: { feedback.append($0) }
        )
        let screenshot = makeScreenshot()
        controller.show(screenshot)
        let card = try #require(controller.cards.first)
        func cleanup() async {
            finished = true
            resumeRecognition?.resume(returning: nil)
            resumeRecognition = nil
            for _ in 0..<50 where !controller.cards.isEmpty {
                for card in controller.cards { close(card) }
                if controller.cards.isEmpty { break }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        do {
            // Wait for the working PNG to finish writing so OCR also exercises disk loading.
            for _ in 0..<100 where card.previewView.fileURL?() == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            let workingFile = try #require(card.previewView.fileURL?())

            let menu = card.makeContextMenu()
            let copyTextIndex = try #require(menu.items.firstIndex { $0.title == String(localized: "Copy Text") })
            menu.performActionForItem(at: copyTextIndex)

            for _ in 0..<100 where resumeRecognition == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            let continuation = try #require(resumeRecognition)
            resumeRecognition = nil
            let buttons = card.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }
            #expect(buttons.allSatisfy { !$0.isEnabled })
            #expect(card.previewView.fileURL?() == nil)
            // Duplicate actions while OCR runs are ignored.
            card.onCopyText?()
            card.onClose?()
            #expect(recognitionCalls == 1)
            #expect(controller.pendingCount == 1)

            continuation.resume(returning: "Hello\nこんにちは")
            for _ in 0..<100 where feedback.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }

            #expect(recognizedSize == CGSize(width: 200, height: 120))
            #expect(feedback == [.copied])
            #expect(pasteboard.pasteboardItems?.map(\.types) == [[.string]])
            #expect(pasteboard.string(forType: .string) == "Hello\nこんにちは")
            #expect(controller.pendingCount == 1)
            #expect(controller.cards.count == 1)
            #expect(!card.showsFeedback)
            #expect(buttons.allSatisfy { $0.isEnabled })
            #expect(FileManager.default.fileExists(atPath: workingFile.path))
        } catch {
            await cleanup()
            throw error
        }
        await cleanup()
    }

    @Test(arguments: [TextCaptureFeedback.noText, .recognitionFailed])
    func copyingTextPreservesClipboardAndKeepsThumbnailWhenNoTextIsCopied(outcome: TextCaptureFeedback) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        try Clipboard.copy(pngData: Data([0]), to: pasteboard)
        let originalChangeCount = pasteboard.changeCount
        var feedback: [TextCaptureFeedback] = []

        let controller = ThumbnailController(
            storage: CaptureStorage(rootDirectory: root.appending(path: "working")),
            showError: { error, _ in Issue.record(error) },
            pasteboard: pasteboard,
            recognizeText: { _ in
                if outcome == .recognitionFailed { throw CaptureError.cannotEncodeImage }
                return nil
            },
            showTextFeedback: { feedback.append($0) }
        )
        controller.show(makeScreenshot())
        let card = try #require(controller.cards.first)
        defer { card.onClose?() }

        card.onCopyText?()
        for _ in 0..<100 where feedback.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(feedback == [outcome])
        #expect(pasteboard.changeCount == originalChangeCount)
        #expect(controller.pendingCount == 1)
        #expect(!card.showsFeedback)
        let buttons = card.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }
        #expect(buttons.allSatisfy { $0.isEnabled })
    }

    @Test func copyingTextDoesNotOverwriteANewerClipboardChange() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        var feedback: [TextCaptureFeedback] = []
        var continuations: [CheckedContinuation<String?, Error>] = []
        var finished = false

        let controller = ThumbnailController(
            storage: CaptureStorage(rootDirectory: root.appending(path: "working")),
            showError: { error, _ in Issue.record(error) },
            pasteboard: pasteboard,
            recognizeText: { _ in
                guard !finished else { return nil }
                return try await withCheckedThrowingContinuation { continuations.append($0) }
            },
            showTextFeedback: { feedback.append($0) }
        )
        let first = makeScreenshot()
        let second = makeScreenshot()
        controller.show(first)
        let firstCard = try #require(controller.cards.first)
        func cleanup() async {
            finished = true
            while !continuations.isEmpty {
                continuations.removeFirst().resume(returning: nil)
            }
            for _ in 0..<50 where !controller.cards.isEmpty {
                for card in controller.cards { close(card) }
                if controller.cards.isEmpty { break }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        do {
            // Case 1: another app changes the clipboard while OCR runs.
            firstCard.onCopyText?()
            for _ in 0..<100 where continuations.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            let firstContinuation = try #require(continuations.isEmpty ? nil : continuations.removeFirst())
            #expect(Clipboard.copy(text: "External copy", to: pasteboard))
            firstContinuation.resume(returning: "Stale OCR")
            let buttons = firstCard.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }
            for _ in 0..<100 where !buttons.allSatisfy({ $0.isEnabled }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(pasteboard.string(forType: .string) == "External copy")
            #expect(feedback.isEmpty)

            // Case 2: copying another thumbnail supersedes an in-flight OCR request.
            controller.show(second)
            let secondCard = try #require(controller.cards.first)
            firstCard.onCopyText?()
            for _ in 0..<100 where continuations.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            let secondContinuation = try #require(continuations.isEmpty ? nil : continuations.removeFirst())
            secondCard.onCopy?()
            secondContinuation.resume(returning: "Superseded OCR")
            for _ in 0..<200 where controller.pendingCount > 1 || !buttons.allSatisfy({ $0.isEnabled }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(pasteboard.data(forType: .png) == (try await ScreenshotWriter.pngData(for: second)))
            #expect(pasteboard.string(forType: .string) == nil)
            #expect(feedback.isEmpty)

            // Case 3: starting Copy Text after an image Copy supersedes the older image Copy.
            let third = makeScreenshot()
            controller.show(third)
            let thirdCard = try #require(controller.cards.first)
            let thirdButtons = thirdCard.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }
            thirdCard.onCopy?()
            firstCard.onCopyText?()
            for _ in 0..<100 where continuations.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            let thirdContinuation = try #require(continuations.isEmpty ? nil : continuations.removeFirst())
            thirdContinuation.resume(returning: "Later OCR")
            for _ in 0..<200 where feedback.isEmpty || !thirdButtons.allSatisfy({ $0.isEnabled }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(feedback == [.copied])
            #expect(pasteboard.string(forType: .string) == "Later OCR")
            #expect(pasteboard.data(forType: .png) == nil)
            #expect(controller.pendingCount == 2)
            #expect(!thirdCard.showsFeedback)
            let thirdFile = try #require(thirdCard.previewView.fileURL?())
            #expect(FileManager.default.fileExists(atPath: thirdFile.path))
        } catch {
            await cleanup()
            throw error
        }
        await cleanup()
    }

    @Test func anOpenContextMenuKeepsThePileSpreadOrPiledUntilItCloses() async throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        controller.show(makeScreenshot())
        controller.show(makeScreenshot())
        let cards = controller.cards
        let stack = try #require(cards[0].superview as? ThumbnailStackView)
        let panel = try #require(stack.window)
        let newest = panel.convertToScreen(cards[0].frame)

        // While piled up, opening a menu before spreadDelay elapses must not spring the pile open.
        stack.pointerLocation = { CGPoint(x: newest.midX, y: newest.midY) }
        stack.mouseEntered(with: try enterExitEvent(.mouseEntered))
        let pileMenu = cards[0].makeContextMenu()
        cards[0].menuWillOpen(pileMenu)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!stack.isSpread)
        cards[0].menuDidClose(pileMenu)
        for _ in 0..<50 where !stack.isSpread {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(stack.isSpread)

        // While spread out, leaving the stack must not collapse the pile until the menu closes.
        let spreadMenu = cards[0].makeContextMenu()
        cards[0].menuWillOpen(spreadMenu)
        #expect(cards[0].isShowingMenu)
        stack.pointerLocation = { CGPoint(x: -10_000, y: -10_000) }
        stack.mouseExited(with: try enterExitEvent(.mouseExited))
        try await Task.sleep(for: .milliseconds(550))
        #expect(stack.isSpread)

        cards[0].menuDidClose(spreadMenu)
        #expect(!cards[0].isShowingMenu)
        for _ in 0..<100 where stack.isSpread {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!stack.isSpread)
    }

    @Test func aCardWithAnOpenMenuStaysVisibleAndCancelsItsMenuIfRemoved() throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        controller.show(makeScreenshot())
        let first = try #require(controller.cards.first)
        let menu = first.makeContextMenu()
        first.menuWillOpen(menu)

        for _ in 0...ThumbnailLayout.maximumCount {
            controller.show(makeScreenshot())
        }
        #expect(first.superview != nil)
        #expect(controller.cards.contains { $0 === first })

        // Removing a card from its superview cancels an open menu cleanly.
        let panel = try #require(first.window)
        let stack = try #require(first.superview as? ThumbnailStackView)
        first.menuDidClose(menu)
        try pull(try #require(controller.cards.firstIndex { $0 === first }), outOf: stack)
        #expect(stack.pulledCard === first)
        settle(controller.cards)
        var removedWhileOpen = false
        let timer = Timer(timeInterval: 0.02, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard first.isShowingMenu else { return }
                removedWhileOpen = true
                first.removeFromSuperview()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }
        let center = first.previewView.convert(
            CGPoint(x: first.previewView.bounds.midX, y: first.previewView.bounds.midY),
            to: nil
        )
        panel.sendEvent(try #require(NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: center,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )))
        #expect(removedWhileOpen)
        #expect(!first.isShowingMenu)
    }

    @Test func rightClickAndControlClickOpenTheContextMenuWithoutTriggeringButtons() throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        controller.show(makeScreenshot())
        let card = try #require(controller.cards.first)
        let panel = try #require(card.window)
        card.paper.removeAllAnimations()
        CALayer.withoutAnimation { card.paper.transform = CATransform3DIdentity }
        CATransaction.flush()

        func sendMenuTrigger(_ type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags, at point: CGPoint) throws -> Bool {
            var opened = false
            let timer = Timer(timeInterval: 0.02, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard card.isShowingMenu else { return }
                    opened = true
                    card.cancelActiveMenu()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            defer { timer.invalidate() }
            if type == .leftMouseDown {
                // Ensure a regressed button click exits its tracking loop instead of hanging.
                NSApp.postEvent(try #require(NSEvent.mouseEvent(
                    with: .leftMouseUp,
                    location: panel.convertPoint(toScreen: point),
                    modifierFlags: modifiers,
                    timestamp: 0,
                    windowNumber: 0,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: 0
                )), atStart: false)
            }
            panel.sendEvent(try #require(NSEvent.mouseEvent(
                with: type,
                location: point,
                modifierFlags: modifiers,
                timestamp: 0,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )))
            if type == .leftMouseDown {
                _ = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true)
            }
            return opened
        }

        let previewCenter = card.previewView.convert(
            CGPoint(x: card.previewView.bounds.midX, y: card.previewView.bounds.midY),
            to: nil
        )
        #expect(try sendMenuTrigger(.rightMouseDown, modifiers: [], at: previewCenter))
        #expect(!card.isShowingMenu)
        #expect(try sendMenuTrigger(.leftMouseDown, modifiers: .control, at: previewCenter))
        #expect(!card.isShowingMenu)

        let closeButton = try #require(
            card.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }.last
        )
        let closeCenter = closeButton.convert(
            CGPoint(x: closeButton.bounds.midX, y: closeButton.bounds.midY),
            to: nil
        )
        #expect(try sendMenuTrigger(.leftMouseDown, modifiers: .control, at: closeCenter))
        #expect(!card.isShowingMenu)
        #expect(controller.cards.count == 1)
    }

    @Test func movingAlongTheTrayTakesOutOneCardAfterAnother() throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        for _ in 0..<4 {
            controller.show(makeScreenshot())
        }
        let cards = controller.cards
        let stack = try #require(cards[0].superview as? ThumbnailStackView)
        let panel = try #require(stack.window)
        let newest = cards[0].frame

        for index in [1, 2, 3, 1] {
            let spread = try pull(index, outOf: stack)
            #expect(stack.pulledCard === cards[index])
            #expect(panel.convertToScreen(cards[index].frame) == spread.pulledFrame(at: index))
            #expect(cards.map(\.showsButtons) == cards.indices.map { $0 == 0 || $0 == index })
            #expect(cards[0].frame == newest)
        }

        // On the way to its buttons the card stays out, even over the strip
        // of another one.
        let spread = try spread(of: stack)
        let start = stack.pointerLocation()
        for step in 1...4 {
            let offset = CGFloat(step) * 25
            stack.pointerLocation = { CGPoint(x: start.x + offset, y: start.y + offset) }
            stack.mouseMoved(with: try mouseMovedEvent())
            #expect(stack.pulledCard === cards[1])
        }
        // Back on the newest card it goes into the tray again.
        stack.pointerLocation = { CGPoint(x: spread.front.midX, y: spread.front.midY) }
        stack.mouseMoved(with: try mouseMovedEvent())
        #expect(stack.pulledCard == nil)
        #expect(stack.isSpread)
    }

    @Test func closingTheCardThatIsOutTakesOutTheNextOne() throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        for _ in 0..<4 {
            controller.show(Screenshot(image: TestImages.make(width: 480, height: 320), scale: 2, capturedAt: Date()))
        }
        let cards = controller.cards
        let stack = try #require(cards[0].superview as? ThumbnailStackView)
        let spread = try pull(2, outOf: stack)
        let buttons = spread.pulledFrame(at: 2)
        stack.pointerLocation = { CGPoint(x: buttons.midX, y: buttons.minY + 18) }
        stack.mouseMoved(with: try mouseMovedEvent())

        close(cards[2])
        #expect(stack.pulledCard === cards[3])
        // The last one gone, it is the turn of the one before it.
        close(cards[3])
        #expect(stack.pulledCard === cards[1])
        close(cards[1])
        #expect(stack.pulledCard == nil)
        #expect(controller.cards.count == 1)
        #expect(controller.cards.first === cards[0])
    }

    @Test func aStripInTheTrayStandsForItsCard() throws {
        let controller = ThumbnailController()
        defer {
            while let card = controller.cards.first { close(card) }
        }
        for _ in 0..<3 {
            controller.show(makeScreenshot())
        }
        let cards = controller.cards
        let stack = try #require(cards[0].superview as? ThumbnailStackView)
        let panel = try #require(stack.window)
        try pull(2, outOf: stack)
        settle(cards)

        let strip = panel.convertPoint(fromScreen: stack.pointerLocation())
        let target = try #require(stack.superview).convert(strip, from: nil)
        // It can be dragged from there, and has its menu.
        #expect(stack.hitTest(target) === cards[2].previewView)

        // With its menu open, the card stays even if the pointer goes on.
        let menu = cards[2].makeContextMenu()
        cards[2].menuWillOpen(menu)
        try pull(1, outOf: stack)
        #expect(stack.pulledCard === cards[2])
        cards[2].menuDidClose(menu)
        #expect(stack.pulledCard === cards[1])
    }

    private func spread(of stack: ThumbnailStackView) throws -> ThumbnailSpread {
        let screen = try #require(NSScreen.underMouse ?? NSScreen.main)
        return try #require(ThumbnailSpread(cardSizes: stack.cards.map(\.frame.size), in: screen.visibleFrame))
    }

    /// Spreads the pile out and puts the pointer on the strip of the card at
    /// `index`.
    @discardableResult
    private func pull(_ index: Int, outOf stack: ThumbnailStackView) throws -> ThumbnailSpread {
        let spread = try spread(of: stack)
        let strip = CGPoint(x: spread.tray.minX + 30, y: spread.stripMiddle(at: index))
        stack.pointerLocation = { strip }
        stack.setSpread(true)
        stack.mouseMoved(with: try mouseMovedEvent())
        return spread
    }

    /// Ends all moves at once.
    private func settle(_ cards: [ThumbnailCardView]) {
        cards.forEach { $0.paper.removeAllAnimations() }
        CATransaction.flush()
    }

    private func closeButton(of card: ThumbnailCardView) throws -> ThumbnailButton {
        try #require(card.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }.last)
    }

    private func mouseMovedEvent() throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: .mouseMoved,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 0,
            pressure: 0
        ))
    }

    private func enterExitEvent(_ type: NSEvent.EventType) throws -> NSEvent {
        try #require(NSEvent.enterExitEvent(
            with: type,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            trackingNumber: 0,
            userData: nil
        ))
    }

    private func close(_ card: ThumbnailCardView) {
        card.onClose?()
    }
}

@MainActor
struct PendingCaptureTests {
    @Test func restoresTheFullImageAndMetadataFromItsPNG() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = CaptureStorage(rootDirectory: directory)
        let original = Screenshot(
            image: TestImages.make(width: 60, height: 40, patchRect: CGRect(x: 0, y: 0, width: 10, height: 10)),
            scale: 2, capturedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let capture = PendingCapture(screenshot: original, storage: storage)
        _ = try await capture.fileURL()

        let restored = try await capture.screenshot()
        #expect(restored.image !== original.image)
        #expect(restored.pointSize == original.pointSize)
        #expect(restored.scale == original.scale)
        #expect(restored.capturedAt == original.capturedAt)
        #expect(TestImages.pixel(of: restored.image, x: 5, y: 5) == .red)
        #expect(TestImages.pixel(of: restored.image, x: 20, y: 20) == .blue)
        let thumbnail = try await capture.thumbnail(maxPixelSize: 20)
        #expect(thumbnail.width == 20)
        #expect(thumbnail.height <= 20)
    }

    @Test func releasesTheOriginalPixelsAfterWritingEvenWhileAPreviewIsHeld() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = CaptureStorage(rootDirectory: directory)
        let released = DispatchSemaphore(value: 0)
        let capture = PendingCapture(
            screenshot: Screenshot(image: TestImages.tracked(released: released), scale: 2, capturedAt: Date()),
            storage: storage
        )
        let thumbnail = try await capture.thumbnail(maxPixelSize: 20)
        _ = try await capture.fileURL()

        func sourceWasReleased() -> Bool {
            released.wait(timeout: .now()) == .success
        }
        var pixelsReleased = false
        for _ in 0..<100 {
            if sourceWasReleased() {
                pixelsReleased = true
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(pixelsReleased)
        #expect(thumbnail.width == 20)
        #expect(try await capture.screenshot().image.width == 60)
    }

    @Test func aThumbnailOfAPartShowsOnlyThatPart() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = CaptureStorage(rootDirectory: directory)
        // Red at the top, blue below.
        let original = Screenshot(
            image: TestImages.make(width: 20, height: 200, patchRect: CGRect(x: 0, y: 0, width: 20, height: 20)),
            scale: 2,
            capturedAt: Date()
        )
        let capture = PendingCapture(screenshot: original, storage: storage)
        let top = CGRect(x: 0, y: 0, width: 10, height: 10)

        let fromMemory = try await capture.thumbnail(of: top, maxPixelSize: 20)
        _ = try await capture.fileURL()
        let fromFile = try await capture.thumbnail(of: top, maxPixelSize: 20)

        for thumbnail in [fromMemory, fromFile] {
            #expect(thumbnail.width == 20)
            #expect(thumbnail.height == 20)
            #expect(TestImages.pixel(of: thumbnail, x: 10, y: 18) == .red)
        }
    }

    @Test func aSmallerThumbnailOfAPartReadFromTheFileShowsOnlyThatPart() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = CaptureStorage(rootDirectory: directory)
        // Red at the top, blue below.
        let original = Screenshot(
            image: TestImages.make(width: 20, height: 200, patchRect: CGRect(x: 0, y: 0, width: 20, height: 20)),
            scale: 2,
            capturedAt: Date()
        )
        let capture = PendingCapture(screenshot: original, storage: storage)
        _ = try await capture.fileURL()

        // Half as many pixels as the part has: the file is read at half its
        // size, where a point is one pixel.
        let thumbnail = try await capture.thumbnail(of: CGRect(x: 0, y: 0, width: 10, height: 10), maxPixelSize: 10)

        #expect(thumbnail.width == 10)
        #expect(thumbnail.height == 10)
        #expect(TestImages.pixel(of: thumbnail, x: 5, y: 5) == .red)
    }

    @Test func keepsTheOriginalWhenWritingTheTemporaryFileFails() async throws {
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let original = makeScreenshot()
        let capture = PendingCapture(screenshot: original, storage: CaptureStorage(rootDirectory: path))
        await #expect(throws: (any Error).self) { try await capture.fileURL() }

        #expect(capture.readyFileURL == nil)
        let restored = try await capture.screenshot()
        #expect(restored.image === original.image)
        #expect(try await capture.thumbnail(maxPixelSize: 20).width == 20)
    }

    @Test func preparesAPNGFileNamedAfterTheCaptureTime() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "pashari-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = CaptureStorage(rootDirectory: directory)
        let screenshot = Screenshot(
            image: TestImages.make(width: 60, height: 40),
            scale: 2,
            capturedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let capture = PendingCapture(screenshot: screenshot, storage: storage)
        let file = try await capture.file()

        #expect(file.url.path.hasPrefix(directory.path))
        #expect(file.url.lastPathComponent == ScreenshotWriter.fileName(capturedAt: screenshot.capturedAt))
        #expect(try Data(contentsOf: file.url) == file.data)
        // Every PNG file starts with these eight bytes.
        #expect(file.data.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
    }

    @Test func twoCapturesFromTheSameSecondDoNotCollide() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "pashari-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = CaptureStorage(rootDirectory: directory)
        let screenshot = Screenshot(
            image: TestImages.make(width: 10, height: 10),
            scale: 1,
            capturedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let first = try await PendingCapture(screenshot: screenshot, storage: storage).file()
        let second = try await PendingCapture(screenshot: screenshot, storage: storage).file()

        #expect(first.url != second.url)
        #expect(first.url.lastPathComponent == second.url.lastPathComponent)
    }

    @Test func removingTheFileDeletesItsFolder() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "pashari-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = CaptureStorage(rootDirectory: directory)
        let screenshot = Screenshot(
            image: TestImages.make(width: 10, height: 10),
            scale: 1,
            capturedAt: Date()
        )
        let capture = PendingCapture(screenshot: screenshot, storage: storage)
        let file = try await capture.file()

        await capture.removeFile()

        #expect(!FileManager.default.fileExists(atPath: file.url.deletingLastPathComponent().path))
    }

    @Test func aFileRemovedBeforeItIsWrittenDoesNotAppearLater() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "pashari-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = CaptureStorage(rootDirectory: directory)
        let screenshot = Screenshot(
            image: TestImages.make(width: 10, height: 10),
            scale: 1,
            capturedAt: Date()
        )

        // Closed straight away, while the PNG may still be encoding.
        await PendingCapture(screenshot: screenshot, storage: storage).removeFile()

        #expect(try FileManager.default.contentsOfDirectory(atPath: storage.directory.path).isEmpty)
    }
}

@MainActor
struct ClipboardTests {
    @Test func copyReplacesThePasteboardContentsWithThePNG() throws {
        // A private pasteboard, so the test leaves the real clipboard alone.
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("pashari-tests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("old text", forType: .string)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])

        try Clipboard.copy(pngData: png, to: pasteboard)

        #expect(pasteboard.data(forType: .png) == png)
        #expect(pasteboard.string(forType: .string) == nil)
    }
}
