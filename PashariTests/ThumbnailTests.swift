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

    @Test func asManyCardsStayAsTheColumnHasRoomFor() {
        let sizes = Array(repeating: CGSize(width: 256, height: 204), count: 40)

        let low = ThumbnailLayout.fittingCount(for: sizes, in: CGRect(x: 0, y: 0, width: 1000, height: 640))
        #expect((8...15).contains(low))
        let large = CGRect(x: 0, y: 0, width: 1000, height: 985)
        #expect(ThumbnailLayout.fittingCount(for: sizes, in: large) == ThumbnailLayout.maximumCount)
        #expect(ThumbnailLayout.fittingCount(for: Array(sizes.prefix(3)), in: large) == 3)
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
        #expect(ThumbnailSpread(cardSizes: sizes, in: area)?.placement(at: 0, focus: nil) == pile.first)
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

    /// The way of a pointer from the newest card up the column, along
    /// `across` from the card's left edge.
    private func way(up spread: ThumbnailSpread, across: CGFloat) -> [(CGPoint, ThumbnailSpread.Focus)] {
        stride(from: spread.front.maxY, through: spread.bounds.maxY, by: 0.5).compactMap { y in
            let point = CGPoint(x: spread.front.minX + across, y: y)
            return spread.focus(at: point).map { (point, $0) }
        }
    }

    @Test(arguments: areas, [2, 3, 5, 9, 24])
    func everyCardStaysOnScreenWhereverThePointerIs(area: CGRect, count: Int) throws {
        let sizes = sizes(count, in: area)
        let spread = try #require(ThumbnailSpread(cardSizes: sizes, in: area))

        #expect(area.contains(spread.bounds))
        for focus in way(up: spread, across: 40).map(\.1) + [nil] {
            for index in sizes.indices {
                let shown = spread.placement(at: index, focus: focus).scaledFrame
                #expect(shown.minX >= spread.front.minX - 0.001 && shown.maxX <= spread.bounds.maxX + 0.001)
                #expect(shown.maxY <= area.maxY - ThumbnailLayout.margin + 0.001)
            }
            // The newest one stays, and the one at the pointer covers its
            // top at most.
            #expect(spread.placement(at: 0, focus: focus).frame == spread.front)
            if let focus {
                #expect(spread.outFrame(at: focus.index, focus: focus).minY >= spread.front.maxY - 32)
            }
        }
    }

    @Test(arguments: areas, [2, 3, 5, 9, 24])
    func goingUpReachesEveryCardInTurnWithItsButtonsAtThePointer(area: CGRect, count: Int) throws {
        let sizes = sizes(count, in: area)
        let spread = try #require(ThumbnailSpread(cardSizes: sizes, in: area))

        var reached: [Int] = []
        for (point, focus) in way(up: spread, across: 40) {
            if reached.last != focus.index { reached.append(focus.index) }
            #expect(spread.contains(point, focus: focus))
            if point.y <= focus.level {
                let buttons = spread.outFrame(at: focus.index, focus: focus).minY
                    ... spread.outFrame(at: focus.index, focus: focus).minY + ThumbnailLayout.toolbarHeight
                #expect(buttons.contains(point.y))
            }
        }
        #expect(reached == Array(1..<sizes.count))
        // Along the very edge of the screen, too.
        for index in 1..<sizes.count {
            let level = spread.focus(on: index).level
            #expect(spread.focus(at: CGPoint(x: area.minX, y: level))?.index == index)
        }
        #expect(spread.focus(at: CGPoint(x: spread.front.midX, y: spread.front.midY)) == nil)
        #expect(spread.focus(at: CGPoint(x: spread.front.maxX + 40, y: spread.focus(on: 1).level)) == nil)
    }

    /// While the same card is at the pointer, nothing may jump: every card
    /// follows the smallest move of the pointer by a small move.
    @Test(arguments: areas, [3, 9, 24])
    func theWaveFollowsThePointerWithoutJumps(area: CGRect, count: Int) throws {
        let sizes = sizes(count, in: area)
        let spread = try #require(ThumbnailSpread(cardSizes: sizes, in: area))
        let way = way(up: spread, across: 40)

        for (before, after) in zip(way, way.dropFirst()) {
            for index in sizes.indices {
                // Cards change places when the pointer goes on to the next.
                guard index != before.1.index, index != after.1.index else { continue }
                let from = spread.placement(at: index, focus: before.1)
                let to = spread.placement(at: index, focus: after.1)
                #expect(abs(to.scaledFrame.midY - from.scaledFrame.midY) < 12)
                #expect(abs(to.scale - from.scale) < 0.04)
            }
        }
    }

    /// Where two cards take turns at the pointer, neither leaps.
    @Test(arguments: areas, [3, 9, 24])
    func cardsTakeTurnsWithoutALeap(area: CGRect, count: Int) throws {
        let fitting = ThumbnailLayout.fittingCount(
            for: Array(repeating: CGSize(width: 256, height: 204), count: count), in: area
        )
        let sizes = Array(repeating: CGSize(width: 256, height: 204), count: fitting)
        let spread = try #require(ThumbnailSpread(cardSizes: sizes, in: area))
        let way = way(up: spread, across: 40)

        for (before, after) in zip(way, way.dropFirst()) where before.1.index != after.1.index {
            for index in [before.1.index, after.1.index] {
                let from = spread.placement(at: index, focus: before.1)
                let to = spread.placement(at: index, focus: after.1)
                #expect(abs(to.frame.midY - from.frame.midY) < 45)
                #expect(abs(to.scale - from.scale) < 0.2)
            }
        }
    }

    /// Cards that have come or gone leave the column out of step with the
    /// pointer. The next card is no farther away for that, and both ends
    /// can still be reached.
    @Test(arguments: [(9, 4, 3), (9, 4, 5), (9, 4, 8), (9, 4, 1), (5, 7, 4), (3, 7, 1)])
    func theColumnCatchesUpWithThePointerAndNeverRunsAgainstIt(count: Int, level: Int, index: Int) throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 256, height: 204)
        let spread = try #require(ThumbnailSpread(cardSizes: Array(repeating: size, count: count), in: area))
        let before = try #require(ThumbnailSpread(cardSizes: Array(repeating: size, count: 9), in: area))
        let x = spread.front.minX + 200
        let start = before.focus(on: level).moved(to: index)

        for direction in [1.0, -1.0] as [CGFloat] {
            var focus = start
            var pointer = CGPoint(x: x, y: focus.level)
            // Nothing happens until the pointer moves.
            #expect(spread.focus(at: pointer, from: pointer, current: focus) == focus)
            var travel: CGFloat = 0
            while true {
                let next = CGPoint(x: x, y: pointer.y + direction)
                guard next.y > spread.front.maxY,
                      let nextFocus = spread.focus(at: next, from: pointer, current: focus)
                else { break }
                #expect((nextFocus.position - focus.position) * direction >= 0)
                travel = nextFocus.index == focus.index ? travel + 1 : 0
                #expect(travel <= 66 || nextFocus.index == (direction > 0 ? count - 1 : 1))
                (pointer, focus) = (next, nextFocus)
            }
            #expect(focus.index == (direction > 0 ? count - 1 : 1))
        }
    }

    /// Way back up after closing cards at the top: the card at the pointer
    /// goes up with it, as far as the column went before.
    @Test func theCardStaysAtThePointerWhereTheColumnWas() throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 256, height: 204)
        let before = try #require(ThumbnailSpread(cardSizes: Array(repeating: size, count: 9), in: area))
        let spread = try #require(ThumbnailSpread(cardSizes: Array(repeating: size, count: 5), in: area))
        var focus = before.focus(on: 7).moved(to: 4)
        let start = CGPoint(x: spread.front.minX + 25, y: focus.level)
        var pointer = start
        for up in Array(repeating: -1.0, count: 80) + Array(repeating: 1, count: 80) {
            let next = CGPoint(x: pointer.x, y: pointer.y + up)
            focus = try #require(spread.focus(at: next, from: pointer, current: focus))
            pointer = next
            #expect(focus.level == pointer.y)
            #expect(spread.contains(pointer, focus: focus))
            #expect(spread.bounds(from: focus).contains(spread.outFrame(at: focus.index, focus: focus)))
        }
        #expect(focus.index == 4)
    }

    /// A card is not lost behind a larger one, however close they are, nor
    /// behind the one that is out.
    @Test(arguments: [
        CGSize(width: 256, height: 92), CGSize(width: 164, height: 92),
        CGSize(width: 256, height: 150), CGSize(width: 120, height: 204),
    ])
    func everyCardShowsAStripOfItsTop(small: CGSize) throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 640)
        for index in 1...10 {
            var sizes = Array(repeating: CGSize(width: 256, height: 204), count: 12)
            let even = try #require(ThumbnailSpread(cardSizes: sizes, in: area))
            sizes[index] = small
            let spread = try #require(ThumbnailSpread(cardSizes: sizes, in: area))
            func tops(_ spread: ThumbnailSpread, _ focus: ThumbnailSpread.Focus?) -> [CGFloat] {
                sizes.indices.dropFirst().map { spread.placement(at: $0, focus: focus).scaledFrame.maxY }
            }
            let resting = tops(spread, nil)
            #expect(zip(resting, resting.dropFirst()).allSatisfy { $1 - $0 > 15.9 })
            // Above the one that is out, a small card shows as much as a
            // large one would. Below it, it sticks out at the bottom.
            for out in 1...11 where out != index {
                let focus = spread.focus(on: out)
                if index > out {
                    #expect(abs(tops(spread, focus)[index - 1] - tops(even, focus)[index - 1]) < 0.01)
                } else if index == out - 1 {
                    let shown = spread.placement(at: index, focus: focus).scaledFrame
                    #expect(shown.minY < spread.outFrame(at: out, focus: focus).minY - 15)
                }
            }
        }
    }

    /// A hand that swings to the side on its way up is not held up.
    @Test func aSlantedMoveGoesThroughTheCardsToo() throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let sizes = Array(repeating: CGSize(width: 256, height: 204), count: 9)
        let spread = try #require(ThumbnailSpread(cardSizes: sizes, in: area))
        func end(across: CGFloat, up: CGFloat) throws -> ThumbnailSpread.Focus {
            var focus = spread.focus(on: 2)
            var pointer = CGPoint(x: spread.front.minX + 20, y: focus.level)
            for _ in 0..<60 {
                let next = CGPoint(x: pointer.x + across, y: pointer.y + up)
                focus = try #require(spread.focus(at: next, from: pointer, current: focus))
                pointer = next
            }
            return focus
        }
        let straight = try end(across: 0, up: 3).position
        #expect(try end(across: 2, up: 3).position == straight)
        #expect(try end(across: 3, up: 3).position == straight)
        // Along the buttons, it need not be level.
        #expect(try end(across: 3, up: 0.6).index == 2)

        // Having come to an end nearly level, it can still go on to the
        // last card there, and does not turn to it on the way back. At the
        // top that goes for the edge of the screen too.
        for (x, across, up, near, end) in [
            (20, 3, 1, 7, 8), (194, -3, 1, 7, 8), (4, 3, -1, 2, 1), (194, -3, -1, 2, 1),
        ] as [(CGFloat, CGFloat, CGFloat, Int, Int)] {
            var pointer = CGPoint(x: spread.front.minX + x, y: spread.focus(on: near).level + up * 25)
            var focus = try #require(spread.focus(at: pointer))
            func go(_ across: CGFloat, _ up: CGFloat, _ count: Int) throws {
                for _ in 0..<count {
                    let next = CGPoint(x: pointer.x + across, y: pointer.y + up)
                    focus = try #require(spread.focus(at: next, from: pointer, current: focus))
                    pointer = next
                }
            }
            try go(across, up, 69)
            #expect(focus.index == near)
            // Up there is the card to go on along, down there little room.
            try go(0, up, up > 0 ? 80 : 14)
            #expect(focus.index == end)
            try go(0, -up, up > 0 ? 60 : 14)
            #expect(focus.index == end)
        }
    }

    @Test func cardsSwellTowardsThePointerAndStillShowPastTheOneThatIsOut() throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        for count in [6, 10, 24] {
            let sizes = Array(repeating: CGSize(width: 256, height: 204), count: count)
            let spread = try #require(ThumbnailSpread(cardSizes: sizes, in: area))
            let focus = spread.focus(on: 3)
            let atRest = sizes.indices.dropFirst().map { spread.placement(at: $0, focus: nil) }
            let wave = sizes.indices.map { spread.placement(at: $0, focus: focus) }

            #expect(Set(atRest.map(\.scale)).count == 1)
            #expect(wave[3].scale == 1)
            #expect(wave[4].scale > wave[5].scale)
            #expect(wave[4].scale < 1)
            #expect(abs(wave[2].scale - wave[4].scale) < 1e-6)
            // Each older card's top shows above all in front of it.
            for (newer, older) in zip(wave.dropFirst(3), wave.dropFirst(4)) {
                #expect(older.scaledFrame.maxY >= newer.scaledFrame.maxY + 8)
            }
        }
    }

    @Test func aTremblingHandBetweenTwoCardsDoesNotSwapThem() throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let sizes = Array(repeating: CGSize(width: 256, height: 204), count: 6)
        let spread = try #require(ThumbnailSpread(cardSizes: sizes, in: area))
        let x = spread.front.minX + 25
        let edge = (spread.focus(on: 2).level + spread.focus(on: 3).level) / 2

        var focus = try #require(spread.focus(at: CGPoint(x: x, y: edge - 10)))
        #expect(focus.index == 2)
        for offset in [2.0, -2, 3, -1, 2] as [CGFloat] {
            focus = try #require(spread.focus(at: CGPoint(x: x, y: edge + offset), current: focus))
            #expect(focus.index == 2)
        }
        focus = try #require(spread.focus(at: CGPoint(x: x, y: edge + 14), current: focus))
        #expect(focus.index == 3)
        // The same on the way back.
        focus = try #require(spread.focus(at: CGPoint(x: x, y: edge - 2), current: focus))
        #expect(focus.index == 3)
        focus = try #require(spread.focus(at: CGPoint(x: x, y: edge - 14), current: focus))
        #expect(focus.index == 2)
    }

    @Test func movingSidewaysIsToldFromMovingAlongTheColumn() {
        let start = CGPoint(x: 50, y: 400)
        #expect(ThumbnailSpread.isSideways(from: start, to: CGPoint(x: 60, y: 400)))
        #expect(ThumbnailSpread.isSideways(from: start, to: CGPoint(x: 40, y: 406)))
        #expect(!ThumbnailSpread.isSideways(from: start, to: CGPoint(x: 60, y: 410)))
        #expect(!ThumbnailSpread.isSideways(from: start, to: CGPoint(x: 50, y: 412)))
        #expect(!ThumbnailSpread.isSideways(from: start, to: start))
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

    @Test(arguments: [false, true])
    func aCopyDoesNotOverwriteWhatAnotherAppCopiedMeanwhile(isGIF: Bool) async throws {
        let sample = try await SampleRecording(format: .gif)
        defer { sample.remove() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let controller = ThumbnailController(
            storage: sample.storage,
            showError: { error, _ in Issue.record(error) },
            pasteboard: pasteboard
        )
        if isGIF { controller.show(sample.recording) } else { controller.show(makeScreenshot()) }
        let card = try #require(controller.cards.first)
        defer { card.onClose?() }
        let buttons = card.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }

        card.onCopy?()
        #expect(Clipboard.copy(text: "Newer", to: pasteboard))
        for _ in 0..<400 where !buttons.allSatisfy({ $0.isEnabled }) {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(buttons.allSatisfy({ $0.isEnabled }))
        #expect(pasteboard.string(forType: .string) == "Newer")
        #expect(controller.pendingCount == 1)
        #expect(!card.showsFeedback && !card.isConvertingGIF)
        let file = try #require(card.previewView.fileURL?())
        #expect(FileManager.default.fileExists(atPath: file.path))
        // The GIF can still be played and trimmed.
        if isGIF { #expect(FileManager.default.fileExists(atPath: sample.recording.url.path)) }

        card.onCopy?()
        for _ in 0..<200 where controller.hasPendingCaptures {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!controller.hasPendingCaptures)
        #expect(pasteboard.string(forType: .string) != "Newer")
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

        settle(cards)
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
        // The newest card has not moved, and the older one is small.
        #expect(panel.convertToScreen(cards[0].frame) == spread.front)
        #expect(stack.outCard == nil)
        settle(cards)
        #expect(CATransform3DIsIdentity(cards[0].paper.transform))
        let small = spread.placement(at: 1, focus: nil).scaledFrame
        let shown = panel.convertToScreen(cards[1].shownFrame)
        #expect(abs(shown.midX - small.midX) < 0.01 && abs(shown.midY - small.midY) < 0.01)
        #expect(abs(shown.width - small.width) < 0.01)
        #expect(cards[0].badgeCount == nil)

        pointer = CGPoint(x: screen.frame.maxX - 1, y: screen.frame.maxY - 1)
        stack.mouseExited(with: try enterExitEvent(.mouseExited))
        for _ in 0..<100 where stack.isSpread {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!stack.isSpread)
        #expect(cards[0].badgeCount == 2)
    }

    @Test func aClickGoesToTheCardShownUnderThePointerWhileCardsMove() async throws {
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
        try await waitForButtons(of: middle)
        try await Task.sleep(for: .seconds(ThumbnailButton.discardingDelay + 0.05))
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
        cards.forEach { $0.finishMoving() }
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
        // The older card, still gliding into the column, covers the upper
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
        cards.forEach { $0.finishMoving() }
        // The top card shows well above its place, as if still on its way
        // down after a card below it closed.
        CALayer.withoutAnimation { cards[1].paper.transform = CATransform3DMakeTranslation(0, 60, 0) }
        CATransaction.flush()

        // Lays the cards out again, the window with them.
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)

        #expect(panel.frame.contains(panel.convertToScreen(cards[1].shownFrame)))
    }

    @Test func theSecondClickOfADoubleClickDoesNotReachTheNextCard() async throws {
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
        // Long enough for Close to take a click.
        try await Task.sleep(for: .seconds(ThumbnailButton.discardingDelay + 0.05))
        cards.forEach { $0.finishMoving() }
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
        cards[1].finishMoving()
        CATransaction.flush()
        let target = try #require(stack.superview).convert(point, from: nil)
        let nextClose = try #require(stack.hitTest(target) as? ThumbnailButton)
        #expect(nextClose !== frontClose)
        try await Task.sleep(for: .seconds(ThumbnailButton.discardingDelay + 0.05))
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
        #expect(stack.outCard === first)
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
        card.finishMoving()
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

    @Test func movingAlongTheColumnBringsOutOneCardAfterAnother() async throws {
        let (controller, stack, cards) = try makeStack(of: 5)
        defer {
            while let card = controller.cards.first { close(card) }
        }
        let panel = try #require(stack.window)
        let newest = cards[0].frame

        for index in [1, 2, 3, 4, 2] {
            let spread = try pull(index, outOf: stack)
            #expect(stack.outCard === cards[index])
            #expect(panel.convertToScreen(cards[index].frame) == spread.outFrame(at: index, focus: spread.focus(on: index)))
            #expect(cards[0].frame == newest)
            // The pointer is on its first button already.
            settle(cards)
            try await waitForButtons(of: cards[index])
            #expect(cards.map(\.showsButtons) == cards.indices.map { $0 == 0 || $0 == index })
            let copy = try #require(cards[index].subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }.first)
            #expect(hit(stack.pointerLocation(), in: stack) === copy)
        }
        // Back on the newest card, it goes back into the column.
        let front = panel.convertToScreen(newest)
        try move(to: CGPoint(x: front.midX, y: front.midY), in: stack)
        #expect(stack.outCard == nil)
        #expect(stack.isSpread)
    }

    /// With the Dock at the bottom of the screen, AppKit would push the
    /// window of a high column down from under the menu bar, and the cards
    /// with it.
    @Test func theWindowMayReachUnderTheMenuBar() throws {
        let screen = try #require(NSScreen.main)
        let panel = ThumbnailPanel()
        defer { panel.close() }
        let bottom = screen.frame.minY + 60
        let frame = CGRect(
            x: screen.frame.minX, y: bottom, width: 300, height: screen.visibleFrame.maxY + 12 - bottom
        )
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        #expect(panel.frame == frame)
    }

    /// The card at the pointer moves with it at once; the spring only takes
    /// care of the rest.
    @Test func theCardAtThePointerClingsToIt() throws {
        let (controller, stack, cards) = try makeStack(of: 5)
        defer {
            while let card = controller.cards.first { close(card) }
        }
        let spread = try pull(2, outOf: stack)
        settle(cards)
        let start = stack.pointerLocation()
        let next = CGPoint(x: start.x, y: start.y + 8)
        let before = cards[2].shownFrame
        let expected = spread.outFrame(at: 2, focus: try #require(spread.focus(at: next))).minY
            - spread.outFrame(at: 2, focus: spread.focus(on: 2)).minY

        try move(to: next, in: stack)

        #expect(stack.outCard === cards[2])
        #expect(expected > 4)
        #expect(abs(cards[2].shownFrame.minY - before.minY - expected) < 0.01)
    }

    /// The buttons come when the pointer rests or turns to them, and leave
    /// the photos alone while it runs through them.
    @Test func theButtonsShowWhenTheyAreNeeded() async throws {
        let (controller, stack, cards) = try makeStack(of: 5)
        defer {
            while let card = controller.cards.first { close(card) }
        }
        let spread = try pull(1, outOf: stack)
        let x = spread.front.minX + 25
        try move(to: CGPoint(x: x, y: spread.focus(on: 2).level), in: stack)
        settle(cards)
        let start = stack.pointerLocation()
        #expect(!cards[2].showsButtons)
        // A click there is one on the photo, and VoiceOver finds no buttons.
        #expect(try closeButton(of: cards[2]).isHiddenOrHasHiddenAncestor)
        #expect(hit(start, in: stack) === cards[2].previewView)

        try await waitForButtons(of: cards[2])
        #expect(cards[2].showsButtons)
        #expect(hit(start, in: stack) is ThumbnailButton)

        // They stay on the way to the last one, even for a shaky hand.
        for step in 1...12 {
            try move(to: CGPoint(x: x + CGFloat(step) * 17, y: start.y + CGFloat(step % 2)), in: stack)
            #expect(cards[2].showsButtons)
            #expect(stack.outCard === cards[2])
        }
        settle(cards)
        #expect(hit(stack.pointerLocation(), in: stack) === (try closeButton(of: cards[2])))

        // Going on hides them, and turning to them brings them at once.
        try move(to: CGPoint(x: x, y: start.y), in: stack)
        try move(to: CGPoint(x: x, y: spread.focus(on: 3).level), in: stack)
        #expect(!cards[2].showsButtons)
        #expect(!cards[3].showsButtons)
        try move(to: CGPoint(x: x + 10, y: spread.focus(on: 3).level), in: stack)
        #expect(cards[3].showsButtons)
        // Those of the newest card are always there.
        #expect(cards[0].showsButtons)
    }

    /// However slowly the pointer goes, the buttons do not flicker.
    @Test func theButtonsStayAwayWhileThePointerCreeps() async throws {
        let (controller, stack, cards) = try makeStack(of: 5)
        defer {
            while let card = controller.cards.first { close(card) }
        }
        let spread = try pull(1, outOf: stack)
        try move(to: CGPoint(x: spread.front.minX + 25, y: spread.focus(on: 2).level - 14), in: stack)
        let start = stack.pointerLocation()
        for step in 1...14 {
            try move(to: CGPoint(x: start.x, y: start.y + CGFloat(step)), in: stack)
            #expect(!cards[2].showsButtons)
            try await Task.sleep(for: .milliseconds(12))
        }
        try await waitForButtons(of: cards[2])
        #expect(cards[2].showsButtons)
    }

    /// Close comes up under a pointer that may be about to click the photo.
    @Test func closeCannotBePressedUntilItShows() async throws {
        let (controller, stack, cards) = try makeStack(of: 3)
        defer {
            while let card = controller.cards.first { close(card) }
        }
        let panel = try #require(stack.window)
        let spread = try pull(1, outOf: stack)
        let level = spread.focus(on: 2).level
        try move(to: CGPoint(x: stack.pointerLocation().x, y: level), in: stack)
        try move(to: CGPoint(x: spread.front.minX + 235, y: level), in: stack)
        settle(cards)
        try await waitForButtons(of: cards[2])
        let closeButton = try closeButton(of: cards[2])
        var point = stack.pointerLocation()
        #expect(hit(point, in: stack) === closeButton)

        func click(_ button: ThumbnailButton) throws {
            func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
                try #require(NSEvent.mouseEvent(
                    with: type,
                    location: type == .leftMouseUp ? point : panel.convertPoint(fromScreen: point),
                    modifierFlags: [],
                    timestamp: 0,
                    windowNumber: type == .leftMouseUp ? 0 : panel.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: type == .leftMouseUp ? 0 : 1
                ))
            }
            NSApp.postEvent(try mouse(.leftMouseUp), atStart: false)
            button.mouseDown(with: try mouse(.leftMouseDown))
            // That of an ignored click is still waiting.
            _ = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true)
        }
        // As if it had just come up, however long the test took to get here.
        cards[2].showsButtons = false
        cards[2].showsButtons = true
        settle(cards)
        try click(closeButton)
        #expect(controller.cards.contains { $0 === cards[2] })

        try await Task.sleep(for: .seconds(ThumbnailButton.discardingDelay + 0.05))
        try click(closeButton)
        #expect(!controller.cards.contains { $0 === cards[2] })

        // Nor on a new capture that comes up under the pointer.
        controller.show(largeScreenshot())
        let newest = try #require(controller.cards.first)
        settle(controller.cards)
        let frame = panel.convertToScreen(newest.frame)
        point = CGPoint(x: frame.minX + 235, y: frame.minY + 18)
        let newClose = try self.closeButton(of: newest)
        #expect(hit(point, in: stack) === newClose)
        try click(newClose)
        #expect(controller.cards.first === newest)
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func closeWarnsWhileThePointerIsOnIt(name: NSAppearance.Name) throws {
        let (controller, stack, cards) = try makeStack(of: 1)
        defer { close(cards[0]) }
        _ = (controller, stack)
        cards[0].appearance = NSAppearance(named: name)
        let colors = ThumbnailStyle.colors(for: cards[0].effectiveAppearance)
        let buttons = cards[0].subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }
        for button in buttons {
            #expect(button.iconInk == colors.ink)
            button.mouseEntered(with: try mouseMovedEvent())
            #expect(button.iconInk == (button === buttons.last ? colors.warning : colors.ink))
            button.mouseExited(with: try mouseMovedEvent())
            #expect(button.iconInk == colors.ink)
        }
    }

    /// Faint icons and the warning still read on the paper: 3:1, as WCAG
    /// asks of icons.
    @Test func iconsReadOnThePaper() throws {
        func luminance(_ parts: [CGFloat]) -> CGFloat {
            zip([0.2126, 0.7152, 0.0722], parts).reduce(0) { sum, part in
                let value = part.1 <= 0.04045 ? part.1 / 12.92 : pow((part.1 + 0.055) / 1.055, 2.4)
                return sum + part.0 * value
            }
        }
        func contrast(_ ink: NSColor, opacity: CGFloat, on paper: CGColor) throws -> CGFloat {
            let paper = try #require(paper.components).prefix(3)
            let ink = [ink.redComponent, ink.greenComponent, ink.blueComponent]
            let shown = zip(ink, paper).map { $0 * opacity + $1 * (1 - opacity) }
            let levels = [luminance(shown), luminance(Array(paper))].sorted()
            return (levels[1] + 0.05) / (levels[0] + 0.05)
        }
        for colors in [ThumbnailStyle.Colors.light, .dark] {
            #expect(try contrast(colors.ink, opacity: CGFloat(ThumbnailButton.faintOpacity), on: colors.paper) >= 3)
            #expect(try contrast(colors.warning, opacity: 1, on: colors.paper) >= 3)
        }
    }

    @Test func aHiddenCardShowsOnceItHasRisenInThePile() throws {
        let (controller, stack, cards) = try makeStack(of: 6)
        defer {
            while let card = controller.cards.first { close(card) }
        }
        _ = stack
        #expect(cards.map(\.paper.opacity) == [1, 1, 1, 1, 1, 0])
        close(cards[0])
        #expect(cards[5].paper.opacity == 1)
    }

    /// No exit comes for the pointer while it drags the picture away.
    @Test func theButtonsAreFaintAgainAfterADrag() throws {
        let (controller, stack, cards) = try makeStack(of: 1)
        defer { close(cards[0]) }
        _ = controller
        let frame = try #require(stack.window).convertToScreen(cards[0].frame)
        let button = try closeButton(of: cards[0])
        cards[0].mouseEntered(with: try mouseMovedEvent())
        #expect(!button.isFaint)
        cards[0].previewView.dragDidEnd(operation: [])
        #expect(
            button.isFaint
                || frame.contains(NSEvent.mouseLocation)
                || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        )
    }

    @Test func aPhotoCanBeTakenByItsPaper() throws {
        let (controller, stack, cards) = try makeStack(of: 1)
        defer { close(cards[0]) }
        _ = controller
        settle(cards)
        let panel = try #require(stack.window)
        let frame = panel.convertToScreen(cards[0].frame)
        #expect(hit(CGPoint(x: frame.minX + 3, y: frame.midY), in: stack) === cards[0].previewView)
        #expect(hit(CGPoint(x: frame.midX, y: frame.maxY - 3), in: stack) === cards[0].previewView)
    }

    /// Up and down the column, at any distance from the edge and with any
    /// rest on the way, a card's worth of movement is the next card.
    @Test(arguments: [10, 60, 110, 150, 200, 250] as [CGFloat])
    func nothingCatchesThePointerOnItsWayUpAndDown(across: CGFloat) async throws {
        let (controller, stack, cards) = try makeStack(of: 6)
        defer {
            while let card = controller.cards.first { close(card) }
        }
        let spread = try spread(of: stack)
        try pull(1, outOf: stack)
        let x = spread.front.minX + across
        var y = spread.focus(on: 1).level
        for index in [1, 2, 3, 4, 5, 4, 3, 2, 1] {
            let end = spread.focus(on: index).level
            // A hand moves in little steps, and never quite straight.
            var step = 0
            while y != end {
                y = end > y ? min(y + 3, end) : max(y - 3, end)
                step += 1
                try move(to: CGPoint(x: x + (step % 3 == 0 ? 3 : 0), y: y), in: stack)
            }
            #expect(stack.outCard === cards[index])
            try await Task.sleep(for: .milliseconds(120))
        }
    }

    @Test func closingTheCardAtThePointerBringsTheNextOneToTheSameSpot() throws {
        let (controller, stack, cards) = try makeStack(of: 5)
        defer {
            while let card = controller.cards.first { close(card) }
        }
        try pull(2, outOf: stack)
        let spot = cards[2].frame.origin
        for (closed, next) in [(2, 3), (3, 4), (4, 1)] {
            close(cards[closed])
            #expect(stack.outCard === cards[next])
            #expect(cards[next].frame.origin == spot)
        }
        close(cards[1])
        #expect(stack.outCard == nil)
        #expect(controller.cards.count == 1)
        #expect(controller.cards.first === cards[0])
    }

    @Test func aNewCaptureDoesNotTakeAwayTheCardAtThePointer() throws {
        let (controller, stack, cards) = try makeStack(of: 4)
        defer {
            while let card = controller.cards.first { close(card) }
        }
        try pull(2, outOf: stack)
        let spot = cards[2].frame.origin

        controller.show(largeScreenshot())

        #expect(controller.cards.count == 5)
        #expect(stack.outCard === cards[2])
        #expect(cards[2].frame.origin == spot)
    }

    @Test func anOpenMenuKeepsItsCardOut() throws {
        let (controller, stack, cards) = try makeStack(of: 4)
        defer {
            while let card = controller.cards.first { close(card) }
        }
        try pull(2, outOf: stack)
        let menu = cards[2].makeContextMenu()
        cards[2].menuWillOpen(menu)
        try pull(1, outOf: stack)
        #expect(stack.outCard === cards[2])
        cards[2].menuDidClose(menu)
        #expect(stack.outCard === cards[1])
    }

    @Test func theSpringBringsACardToItsPlace() {
        guard !ThumbnailMotion.isReduced else { return }
        let card = ThumbnailCardView(imageSize: CGSize(width: 480, height: 320))
        let size = card.frame.size
        card.place(at: .init(frame: CGRect(origin: .zero, size: size)), animated: false)
        let target = ThumbnailLayout.Placement(
            frame: CGRect(origin: CGPoint(x: 40, y: 300), size: size), angle: 0.1, scale: 0.5
        )
        card.place(at: target, animated: true)
        #expect(abs(card.shownFrame.midY - size.height / 2) < 0.01)

        var time = 0.0
        var highest: CGFloat = 0
        while card.advance(by: 1.0 / 120), time < 2 {
            time += 1.0 / 120
            highest = max(highest, card.shownFrame.midY)
        }
        // Soon, and with hardly any overshoot.
        #expect(time < 0.8)
        #expect(highest < target.frame.midY + 10)
        #expect(abs(card.shownFrame.midY - target.frame.midY) < 0.01)
        #expect(abs(hypot(card.paper.transform.m11, card.paper.transform.m12) - 0.5) < 1e-9)
        // A late frame does not throw it off.
        card.place(at: .init(frame: CGRect(origin: .zero, size: size)), animated: true)
        _ = card.advance(by: 1.0 / 30)
        #expect(card.shownFrame.midY < target.frame.midY)
        #expect(card.shownFrame.midY > size.height / 2)
    }

    private func largeScreenshot() -> Screenshot {
        Screenshot(image: TestImages.make(width: 480, height: 320), scale: 2, capturedAt: Date())
    }

    private func makeStack(
        of count: Int
    ) throws -> (ThumbnailController, ThumbnailStackView, [ThumbnailCardView]) {
        let controller = ThumbnailController()
        for _ in 0..<count {
            controller.show(largeScreenshot())
        }
        let cards = controller.cards
        try #require(cards.count == count)
        return (controller, try #require(cards[0].superview as? ThumbnailStackView), cards)
    }

    private func spread(of stack: ThumbnailStackView) throws -> ThumbnailSpread {
        let screen = try #require(NSScreen.underMouse ?? NSScreen.main)
        return try #require(ThumbnailSpread(cardSizes: stack.cards.map(\.frame.size), in: screen.visibleFrame))
    }

    private func move(to point: CGPoint, in stack: ThumbnailStackView) throws {
        stack.pointerLocation = { point }
        stack.mouseMoved(with: try mouseMovedEvent())
    }

    /// Spreads the pile out and puts the pointer on the card at `index`, on
    /// the left, where its first button comes.
    @discardableResult
    private func pull(_ index: Int, outOf stack: ThumbnailStackView) throws -> ThumbnailSpread {
        let spread = try spread(of: stack)
        let point = CGPoint(x: spread.front.minX + 25, y: spread.focus(on: index).level)
        stack.pointerLocation = { point }
        stack.setSpread(true)
        try move(to: point, in: stack)
        return spread
    }

    /// The view a click at `point`, on the screen, goes to.
    private func hit(_ point: CGPoint, in stack: ThumbnailStackView) -> NSView? {
        guard let window = stack.window, let frameView = stack.superview else { return nil }
        return stack.hitTest(frameView.convert(window.convertPoint(fromScreen: point), from: nil))
    }

    private func waitForButtons(of card: ThumbnailCardView) async throws {
        for _ in 0..<100 where !card.showsButtons {
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Ends all moves at once.
    private func settle(_ cards: [ThumbnailCardView]) {
        cards.forEach { $0.finishMoving() }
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
    @Test func onlyTheNewestRequestOnAnUnchangedPasteboardIsCurrent() {
        let pasteboard = NSPasteboard.withUniqueName()
        let other = NSPasteboard.withUniqueName()
        defer {
            pasteboard.releaseGlobally()
            other.releaseGlobally()
        }
        let first = ClipboardRequest(for: pasteboard)
        #expect(first.isCurrent)

        let second = ClipboardRequest(for: pasteboard)
        _ = ClipboardRequest(for: other)
        #expect(!first.isCurrent)
        #expect(second.isCurrent)

        #expect(Clipboard.copy(text: "Newer", to: pasteboard))
        #expect(!second.isCurrent)
    }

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
