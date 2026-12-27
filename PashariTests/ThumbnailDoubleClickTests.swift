import AppKit
import Testing

@testable import Pashari

/// Double-clicks go through the real window here: AppKit sends the second
/// press of a double-click to the view that took the first one, wherever it
/// lands.
@MainActor
@Suite(.takesTurnsOnTheScreen)
struct ThumbnailDoubleClickTests {
    @Test(arguments: [
        CGPoint(x: 0.5, y: 0.6), // The picture.
        CGPoint(x: 0.015, y: 0.6), // The paper beside it.
    ])
    func aDoubleClickOnThePhotoAnnotatesTheScreenshot(part: CGPoint) async throws {
        let pile = try Pile(of: 1)
        defer { pile.clear() }
        let photo = pile.point(at: part, on: pile.cards[0])

        try pile.click(at: photo, count: 1)
        #expect(try await pile.opened().isEmpty)

        try pile.click(at: photo, count: 2)
        #expect(try await pile.opened() == [0])
        #expect(pile.controller.cards.isEmpty)
    }

    @Test func twoSeparateClicksOpenNothing() async throws {
        let pile = try Pile(of: 1)
        defer { pile.clear() }
        let photo = pile.point(on: pile.cards[0])

        try pile.click(at: photo, count: 1)
        try pile.click(at: photo, count: 1)

        #expect(try await pile.opened().isEmpty)
    }

    @Test func aDoubleClickPlaysARecording() async throws {
        let sample = try await SampleRecording()
        defer { sample.remove() }
        let controller = ThumbnailController(storage: sample.storage)
        var played: [URL] = []
        controller.onPlay = { played.append($0.url) }
        controller.show(sample.recording)
        let card = try #require(controller.cards.first)
        let pile = try Pile(showing: [card], from: controller)
        defer { pile.clear() }

        try pile.click(at: pile.point(on: card), count: 1)
        #expect(played.isEmpty)
        try pile.click(at: pile.point(on: card), count: 2)

        #expect(played == [sample.recording.url])
    }

    @Test func aDoubleClickOnARecordingThatCannotPlayDoesNothing() throws {
        let card = ThumbnailCardView(imageSize: CGSize(width: 240, height: 160), duration: 3, canPlay: false)
        var didOpen = false
        card.onPlay = { didOpen = true }
        card.onAnnotate = { didOpen = true }
        let panel = ThumbnailPanel()
        defer { panel.close() }
        let area = try #require(NSScreen.main).visibleFrame
        panel.stackView.pointerLocation = { CGPoint(x: -10_000, y: -10_000) }
        panel.stackView.show([card], pendingCount: 1, in: area)
        card.finishMoving()
        let photo = CGPoint(x: card.frame.midX, y: card.frame.midY)

        try Pile.click(at: photo, count: 1, in: panel)
        try Pile.click(at: photo, count: 2, in: panel)

        #expect(!didOpen)
    }

    /// Dragged on the second press, the photo comes along instead, also if
    /// its file is not ready yet and the pointer comes back.
    @Test func movingOnTheSecondPressDragsThePhotoInstead() async throws {
        let pile = try Pile(of: 1)
        defer { pile.clear() }
        let photo = pile.point(on: pile.cards[0])
        var dragsAsked = 0
        pile.cards[0].previewView.fileURL = {
            dragsAsked += 1
            return nil
        }

        try pile.click(at: photo, count: 1)
        try pile.send(.leftMouseDown, at: photo, count: 2)
        try pile.send(.leftMouseDragged, at: CGPoint(x: photo.x + 9, y: photo.y), count: 2)
        #expect(dragsAsked == 1)
        try pile.send(.leftMouseDragged, at: photo, count: 2)
        try pile.send(.leftMouseUp, at: photo, count: 2)

        #expect(try await pile.opened().isEmpty)
    }

    @Test func aShakyDoubleClickStillOpens() async throws {
        let pile = try Pile(of: 1)
        defer { pile.clear() }
        let photo = pile.point(on: pile.cards[0])

        try pile.click(at: photo, count: 1)
        try pile.send(.leftMouseDown, at: photo, count: 2)
        try pile.send(.leftMouseDragged, at: CGPoint(x: photo.x + 2, y: photo.y), count: 2)
        try pile.send(.leftMouseUp, at: CGPoint(x: photo.x + 2, y: photo.y), count: 2)

        #expect(try await pile.opened() == [0])
    }

    // MARK: - The very photo that was double-clicked

    @Test func thePhotoShownThereOpensWhileCardsGlide() async throws {
        let pile = try Pile(of: 3)
        defer { pile.clear() }
        try pile.spread(at: 1)
        // The views of the card that is out have arrived; its photo is still
        // on its way, over the newest card.
        pile.showOutCardOverTheNewest()
        let photo = pile.point(on: pile.cards[0])
        #expect(pile.hit(photo) === pile.cards[1].previewView)

        try pile.click(at: photo, count: 1)
        try pile.click(at: photo, count: 2)

        #expect(try await pile.opened() == [1])
    }

    @Test func nothingOpensWhenTheColumnMovesOnBetweenTheClicks() async throws {
        let pile = try Pile(of: 4)
        defer { pile.clear() }
        let first = try pile.spread(at: 1)
        #expect(pile.hit(first) === pile.cards[1].previewView)
        try pile.click(at: first, count: 1)

        let second = try pile.spread(at: 2)
        #expect(pile.hit(second) === pile.cards[2].previewView)
        try pile.click(at: second, count: 2)

        #expect(try await pile.opened().isEmpty)
        #expect(pile.controller.cards.count == 4)
    }

    @Test func nothingOpensWhenTheFirstClickSpreadThePile() async throws {
        let pile = try Pile(of: 2)
        defer { pile.clear() }
        // The top edge of the older card sticks out above the newest one.
        let edge = CGPoint(x: pile.cards[0].frame.midX, y: pile.cards[0].frame.maxY + 5)
        #expect(pile.hit(edge) === pile.stack)
        pile.stack.pointerLocation = { [panel = pile.panel] in panel.convertPoint(toScreen: edge) }
        try pile.click(at: edge, count: 1)
        #expect(pile.stack.isSpread)

        // Now that very card is out there.
        pile.settle()
        #expect(pile.hit(edge) === pile.cards[1].previewView)
        try pile.click(at: edge, count: 2)

        #expect(try await pile.opened().isEmpty)
    }

    @Test func theNewestPhotoOpensThoughThePileSpreadsBetweenTheClicks() async throws {
        let pile = try Pile(of: 3)
        defer { pile.clear() }
        let photo = pile.point(on: pile.cards[0])

        try pile.click(at: photo, count: 1)
        pile.stack.setSpread(true)
        try pile.click(at: photo, count: 2)

        #expect(try await pile.opened() == [0])
    }

    @Test func theOldestPhotoOpensAtTheTopOfTheColumn() async throws {
        let pile = try Pile(of: 5)
        defer { pile.clear() }
        let level = try pile.spread(at: 4)
        // Up from there, past the column, the pointer gets onto the picture.
        let photo = CGPoint(x: level.x + 60, y: level.y + 90)
        try pile.movePointer(to: photo)
        pile.settle()
        #expect(pile.hit(photo) === pile.cards[4].previewView)

        try pile.click(at: photo, count: 1)
        try pile.click(at: photo, count: 2)

        #expect(try await pile.opened() == [4])
    }

    @Test func nothingOpensWhenANewCaptureComesBetweenTheClicks() async throws {
        let pile = try Pile(of: 1)
        defer { pile.clear() }
        let photo = pile.point(on: pile.cards[0])
        try pile.click(at: photo, count: 1)

        pile.controller.show(makeScreenshot())
        let newest = try #require(pile.controller.cards.first)
        newest.finishMoving()
        let onNewest = pile.point(on: newest)
        #expect(pile.hit(onNewest) === newest.previewView)
        try pile.click(at: onNewest, count: 2)

        #expect(try await pile.opened().isEmpty)
        #expect(pile.controller.cards.count == 2)
    }

    /// AppKit gives the second press to the next card once the first is gone.
    @Test func nothingOpensWhenThePhotoGoesAwayBetweenTheClicks() async throws {
        let pile = try Pile(of: 2)
        defer { pile.clear() }
        let photo = pile.point(on: pile.cards[0])
        try pile.click(at: photo, count: 1)
        pile.cards[0].onClose?()
        for _ in 0..<100 where pile.cards[0].superview != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(pile.cards[0].superview == nil)
        pile.settle()
        #expect(pile.hit(photo) === pile.cards[1].previewView)

        try pile.click(at: photo, count: 2)

        #expect(try await pile.opened().isEmpty)
    }

    // MARK: - Photos that are not there to use

    @Test func aBusyPhotoDoesNotOpen() async throws {
        let pile = try Pile(of: 1)
        defer { pile.clear() }
        pile.cards[0].setActionsEnabled(false)

        try pile.click(at: pile.point(on: pile.cards[0]), count: 1)
        try pile.click(at: pile.point(on: pile.cards[0]), count: 2)

        #expect(try await pile.opened().isEmpty)
        #expect(pile.controller.cards.count == 1)
    }

    @Test func aPhotoWithANoteDoesNotOpenNorDoesTheOneUnderIt() async throws {
        let pile = try Pile(of: 2)
        defer { pile.clear() }
        let photo = pile.point(on: pile.cards[0])
        pile.cards[0].showFeedback(CaptureFeedbackView(message: "Copied"))

        try pile.click(at: photo, count: 1)
        try pile.click(at: photo, count: 2)

        #expect(try await pile.opened().isEmpty)
    }

    @Test func aPhotoThatFadesAwayDoesNotOpenNorDoesTheOneUnderIt() async throws {
        guard !ThumbnailMotion.isReduced else { return }
        let pile = try Pile(of: 2)
        defer { pile.clear() }
        let photo = pile.point(on: pile.cards[0])
        pile.cards[0].onClose?()
        pile.cards[1].finishMoving()
        // The next card is in its place already, still under it.
        try #require(pile.cards[0].superview != nil)
        #expect(pile.hit(photo) === pile.cards[1].previewView)

        try pile.click(at: photo, count: 1)
        try pile.click(at: photo, count: 2)

        #expect(try await pile.opened().isEmpty)
        #expect(pile.controller.cards.count == 1)
    }

    /// Closed on its way, a photo fades where it shows, not where it was
    /// going.
    @Test func nothingOpensUnderAPhotoThatFadesAwayOnItsWay() async throws {
        guard !ThumbnailMotion.isReduced else { return }
        let pile = try Pile(of: 3)
        defer { pile.clear() }
        try pile.spread(at: 1)
        pile.showOutCardOverTheNewest()
        // Near the edge, which the fading photo shrinks away from.
        let edge = pile.point(at: CGPoint(x: 0.03, y: 0.6), on: pile.cards[0])
        #expect(pile.hit(edge) === pile.cards[1].previewView)
        pile.cards[1].onClose?()
        #expect(pile.hit(edge) === pile.cards[0].previewView)

        try pile.click(at: edge, count: 1)
        try pile.click(at: edge, count: 2)

        #expect(try await pile.opened().isEmpty)
    }
}

/// A controller's thumbnails, with the pointer away from them.
@MainActor
private final class Pile {
    let controller: ThumbnailController
    let stack: ThumbnailStackView
    let panel: NSWindow
    /// Newest first, as they were at the start.
    let cards: [ThumbnailCardView]
    /// Files of its own, gone with it: any left behind would make the next
    /// run of the app offer to recover them.
    private var storage: TestStorage?
    private var captureTimes: [Date] = []
    private var annotated: [Date] = []

    init(showing cards: [ThumbnailCardView], from controller: ThumbnailController) throws {
        self.controller = controller
        self.cards = cards
        stack = try #require(cards.first?.superview as? ThumbnailStackView)
        panel = try #require(stack.window)
        stack.pointerLocation = { CGPoint(x: -10_000, y: -10_000) }
        settle()
    }

    convenience init(of count: Int) throws {
        let storage = try TestStorage()
        let controller = ThumbnailController(storage: storage.storage, showError: { error, _ in Issue.record(error) })
        // Each has a time of its own, to tell them apart by.
        let times = (0..<count).map { Date(timeIntervalSinceReferenceDate: 800_000_000 - Double($0) * 60) }
        for time in times.reversed() {
            controller.show(Screenshot(image: TestImages.make(width: 480, height: 320), scale: 2, capturedAt: time))
        }
        try #require(controller.cards.count == count)
        try self.init(showing: controller.cards, from: controller)
        self.storage = storage
        captureTimes = times
        controller.onAnnotate = { [weak self] screenshot, _ in self?.annotated.append(screenshot.capturedAt) }
    }

    /// Which of the first `cards` have been opened to annotate, once
    /// anything on its way there has arrived.
    func opened() async throws -> [Int?] {
        for _ in 0..<30 where annotated.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        return annotated.map(captureTimes.firstIndex(of:))
    }

    func clear() {
        while let card = controller.cards.first { card.onClose?() }
        storage?.remove()
    }

    func settle() {
        cards.forEach { $0.finishMoving() }
        CATransaction.flush()
    }

    /// Spreads the pile out with the pointer at the card at `index`, whose
    /// buttons do not show yet. Returns where that is in the window.
    @discardableResult
    func spread(at index: Int) throws -> CGPoint {
        let screen = try #require(NSScreen.underMouse ?? NSScreen.main)
        let spread = try #require(ThumbnailSpread(cardSizes: cards.map(\.frame.size), in: screen.visibleFrame))
        let point = CGPoint(x: spread.front.minX + 25, y: spread.focus(on: index).level)
        stack.pointerLocation = { point }
        stack.setSpread(true)
        try movePointer(to: panel.convertPoint(fromScreen: point))
        settle()
        try #require(stack.outCard === cards[index])
        return panel.convertPoint(fromScreen: point)
    }

    /// Holds the photo of the second card, as if on its way, over the first.
    func showOutCardOverTheNewest() {
        let height = cards[0].frame.minY - cards[1].frame.minY
        CALayer.withoutAnimation { cards[1].paper.transform = CATransform3DMakeTranslation(0, height, 0) }
        CATransaction.flush()
    }

    func movePointer(to point: CGPoint) throws {
        let onScreen = panel.convertPoint(toScreen: point)
        stack.pointerLocation = { onScreen }
        stack.mouseMoved(with: try Self.event(.mouseMoved, at: point, count: 0, in: panel))
    }

    /// The point at `part` (0 to 1 each way) of `card`, in the window.
    func point(at part: CGPoint = CGPoint(x: 0.5, y: 0.6), on card: ThumbnailCardView) -> CGPoint {
        stack.convert(
            CGPoint(x: card.frame.minX + card.frame.width * part.x, y: card.frame.minY + card.frame.height * part.y),
            to: nil
        )
    }

    /// The view a click at `point`, in the window, goes to.
    func hit(_ point: CGPoint) -> NSView? {
        stack.hitTest(stack.superview?.convert(point, from: nil) ?? point)
    }

    func click(at point: CGPoint, count: Int) throws {
        try Self.click(at: point, count: count, in: panel)
    }

    func send(_ type: NSEvent.EventType, at point: CGPoint, count: Int) throws {
        panel.sendEvent(try Self.event(type, at: point, count: count, in: panel))
    }

    static func click(at point: CGPoint, count: Int, in panel: NSWindow) throws {
        panel.sendEvent(try event(.leftMouseDown, at: point, count: count, in: panel))
        panel.sendEvent(try event(.leftMouseUp, at: point, count: count, in: panel))
    }

    private static func event(
        _ type: NSEvent.EventType, at point: CGPoint, count: Int, in panel: NSWindow
    ) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: count,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
    }
}
