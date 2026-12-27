import CoreGraphics

/// Where the cards go while the pile is spread out, in AppKit screen
/// coordinates (y grows upwards).
///
/// The newest card stays where it is. The older ones stand above it in a
/// column along the edge of the screen, small, newest at the bottom, each
/// showing at least a strip of its top. Around the pointer the column swells
/// like the Dock: the card there is out at its full size, with its buttons
/// right under the pointer, and the others make way. All of it follows the
/// pointer continuously, so moving along the column sends a wave through it.
struct ThumbnailSpread {
    /// What the pointer is at in the column.
    struct Focus: Equatable {
        /// Counted in cards from the bottom of the column: 2.5 is the middle
        /// of the third one.
        var position: CGFloat
        /// How high the pointer is.
        var level: CGFloat
        /// The card that is out, counted from the newest card, which is 0
        /// and not in the column.
        var index: Int
        /// How high the column went when the pointer came. It still counts
        /// as the column after cards at the top have gone, so that the one
        /// at the pointer stays with it.
        fileprivate var ceiling: CGFloat

        /// How far the pointer is from the middle of the card that is out,
        /// in cards: about half a card at most.
        fileprivate var offset: CGFloat { position + 0.5 - CGFloat(index) }

        /// The same place on another card.
        func moved(to index: Int) -> Focus {
            Focus(position: position + CGFloat(index - self.index), level: level, index: index, ceiling: ceiling)
        }
    }

    /// How large the cards in the column are at rest, compared to a full one.
    private static let restingScale: CGFloat = 0.34
    /// Next to the card that is out, the others get no larger than this.
    private static let largestScale: CGFloat = 0.86
    /// How far the wave reaches, in cards.
    private static let reach: CGFloat = 2.6
    /// How much of a card shows at rest: at most, and at least, however many
    /// there are.
    private static let strips: ClosedRange<CGFloat> = 16...58
    /// The pointer counts as on something this far around it.
    static let slack: CGFloat = 6

    let front: CGRect
    private let sizes: [CGSize]
    private let area: CGRect
    private let strip: CGFloat

    /// `cardSizes` start with the newest card.
    init?(cardSizes: [CGSize], in area: CGRect) {
        guard let first = cardSizes.first else { return nil }
        sizes = cardSizes
        self.area = area
        front = ThumbnailLayout.frontFrame(for: first, in: area)
        strip = Self.strip(for: cardSizes.count - 1, in: Self.room(aboveCardOfHeight: first.height, in: area))
    }

    private static let fullSize = ThumbnailLayout.cardSize(for: ThumbnailLayout.maximumPreviewSize)
    private static let tileSize = CGSize(width: fullSize.width * restingScale, height: fullSize.height * restingScale)
    /// From the level of the pointer to the middle of a full-size card.
    private static let outLift = (fullSize.height - ThumbnailLayout.toolbarHeight) / 2
    /// From the level of the pointer to the top of the card that is out.
    private static let outHeight = fullSize.height - ThumbnailLayout.toolbarHeight / 2

    /// The height there is for the column.
    private static func room(aboveCardOfHeight height: CGFloat, in area: CGRect) -> CGFloat {
        area.height - ThumbnailLayout.margin * 2 - height - ThumbnailLayout.spacing
    }

    /// How much shows of each of `count` cards. The column has to stay on
    /// screen while the card that is out pushes the older ones up.
    private static func strip(for count: Int, in room: CGFloat) -> CGFloat {
        let count = CGFloat(count)
        let forOut = (room - tileSize.height / 2 - outHeight) / max(count - 0.5, 1)
        let forOthers = (room - outHeight - tileSize.height) / max(count - 2.5, 1)
        return min(max(min(forOut, forOthers), 1), strips.upperBound)
    }

    /// How many older cards there is room for above a newest one of `height`.
    static func capacity(aboveCardOfHeight height: CGFloat, in area: CGRect) -> Int {
        let room = room(aboveCardOfHeight: height, in: area)
        guard room >= fullSize.height else { return 0 }
        return (1...ThumbnailLayout.maximumCount).last { strip(for: $0, in: room) >= strips.lowerBound } ?? 1
    }

    // MARK: - The column

    private var olderCount: Int { sizes.count - 1 }
    private var bottom: CGFloat { front.maxY + ThumbnailLayout.spacing }

    /// The middle, at rest, of the card at `position` in the column.
    private func restingLevel(at position: CGFloat) -> CGFloat {
        bottom + Self.tileSize.height / 2 + position * strip
    }

    /// The top of the part of the column where the pointer changes the card.
    private var top: CGFloat { restingLevel(at: CGFloat(olderCount) - 0.5) }

    /// Whether `point` is where the pointer goes through the cards: over
    /// their whole width, and to the edge of the screen next to them, where
    /// it is easiest. The first card starts a little below the top of the
    /// newest one, so that a hand that is not quite still there does not
    /// send it in and out.
    private func isInColumn(_ point: CGPoint, upTo top: CGFloat) -> Bool {
        olderCount > 0
            && point.x >= area.minX && point.x <= front.minX + Self.fullSize.width + Self.slack
            && point.y >= front.maxY - Self.slack && point.y <= top
    }

    /// Everything the cards may cover, wherever the pointer goes from `focus`.
    func bounds(from focus: Focus?) -> CGRect {
        guard olderCount > 0 else { return front }
        let highest = min(max(top, focus?.ceiling ?? top) + Self.outHeight + Self.tileSize.height, area.maxY - ThumbnailLayout.margin)
        return front.union(CGRect(
            x: front.minX,
            y: front.minY,
            width: Self.fullSize.width,
            height: max(highest - front.minY, 0)
        ))
    }

    var bounds: CGRect { bounds(from: nil) }

    // MARK: - Cards

    /// Where the card at `index` goes while the pointer is at `focus`.
    func placement(at index: Int, focus: Focus?) -> ThumbnailLayout.Placement {
        guard index > 0 else { return .init(frame: front) }
        if let focus, focus.index == index {
            return .init(frame: outFrame(at: index, focus: focus))
        }
        let size = sizes[index]
        // Small cards need not shrink as much as large ones.
        let resting = min(Self.tileSize.width / size.width, Self.tileSize.height / size.height, 1)
        var scale = resting
        // The tops are where those of full-size cards would be, or a larger
        // card would cover a small one.
        var level = restingLevel(at: CGFloat(index - 1)) + (Self.tileSize.height - size.height * resting) / 2
        if let focus {
            let distance = CGFloat(index) - 0.5 - focus.position
            let swelling = pow(Self.swelling(at: distance), 1.5)
            func swollen(_ resting: CGFloat) -> CGFloat {
                max(resting, min(resting + (1 - resting) * swelling, Self.largestScale))
            }
            scale = swollen(resting)
            let spare = (Self.fullSize.height * swollen(Self.restingScale) - size.height * scale) / 2
            // Right below the card that is out, a card shows at its bottom.
            let side = distance > 0 ? 1 : 1 - 2 * min(Self.nearness(at: distance) * 1.6, 1)
            level = focus.level + distance * strip + shift(at: distance) + spare * side
        }
        let shown = CGSize(width: size.width * scale, height: size.height * scale)
        level = min(level, area.maxY - ThumbnailLayout.margin - shown.height / 2)
        return .init(
            frame: CGRect(
                x: front.minX + shown.width / 2 - size.width / 2,
                y: level - size.height / 2,
                width: size.width,
                height: size.height
            ),
            scale: scale
        )
    }

    /// 1 at the crest of the wave, falling smoothly to 0 at its ends.
    private static func swelling(at distance: CGFloat) -> CGFloat {
        let distance = abs(distance)
        guard distance < reach else { return 0 }
        return (1 + cos(.pi * distance / reach)) / 2
    }

    /// How far a card is from its place in an even column. At the pointer it
    /// is where the card that is out is, so that cards take turns there
    /// without a leap; farther away it makes way for that card, of which
    /// there is more above the pointer than below.
    private func shift(at distance: CGFloat) -> CGFloat {
        let up = Self.outHeight + Self.tileSize.height / 4 - strip * 2
        let down = max(0, (60 - strip) * 1.2)
        let near = Self.nearness(at: distance)
        return Self.outLift * near + (distance > 0 ? up : -down) * (1 - near)
    }

    /// 1 at the pointer, falling smoothly to 0 a little over two cards away.
    private static func nearness(at distance: CGFloat) -> CGFloat {
        (1 + cos(.pi * min(abs(distance) / 2.2, 1))) / 2
    }

    /// The card at `index` at its full size, its buttons at the pointer. It
    /// gives way a little as the pointer moves on to the next card.
    func outFrame(at index: Int, focus: Focus) -> CGRect {
        let size = sizes[index]
        let y = focus.level - ThumbnailLayout.toolbarHeight / 2 - focus.offset * 16
        let highest = area.maxY - ThumbnailLayout.margin - size.height
        return CGRect(
            x: front.minX,
            y: min(y, highest),
            width: size.width,
            height: size.height
        )
    }

    /// The middle of the card at `index` in the column, for a pointer there.
    func focus(on index: Int) -> Focus {
        let position = CGFloat(index - 1)
        return Focus(position: position + 0.5, level: restingLevel(at: position), index: index, ceiling: top)
    }

    // MARK: - Pointer

    /// What `point` is at in the column. Above it, but still on the last
    /// card at its full size, that is the last card.
    ///
    /// Coming from `previous`, where it was at `current`, the pointer goes
    /// through the cards as it moves up and down, wherever it is on them and
    /// however slowly. Sideways, along the buttons, it stays at the card.
    ///
    /// The one at the pointer need not be the one that belongs there: cards
    /// may have come or gone, or the pointer came at a slant. The next one
    /// is never farther away than usual then, and closer if the cards that
    /// are left would not fit into the way that is left.
    func focus(at point: CGPoint, from previous: CGPoint? = nil, current: Focus? = nil) -> Focus? {
        guard olderCount > 0 else { return nil }
        let highest = max(top, current?.ceiling ?? top)
        let level = min(point.y, highest)
        let base = restingLevel(at: -0.5)
        let last = CGFloat(olderCount)

        var position: CGFloat
        if let current {
            position = current.position
            // Past either end of the column there is a little room to go on
            // to the last card there, if the pointer is not at it yet.
            let floor = front.maxY - Self.slack
            let summit = highest + base - floor
            let from = current.level < highest ? current.level : max(previous?.y ?? highest, highest)
            if level < current.level {
                let left = max(level - floor, 0) / max(current.level - floor, 1)
                position = min(position - (max(current.level, base) - max(level, base)) / strip, position * left)
            } else if point.y > from {
                let from = max(from, base)
                let to = max(point.y, base)
                let left = max(summit - to, 0) / max(summit - from, 1)
                position = max(position + (to - from) / strip, last - (last - position) * left)
            }
            position = current.position
                + (position - current.position) * Self.steepness(from: previous ?? point, to: point)
        } else {
            position = (level - base) / strip
        }
        position = min(max(position, 0), last)

        var index = min(Int(position), olderCount - 1) + 1
        if let current, current.index <= olderCount {
            // A hand that is not quite still at the edge of a card must not
            // make two of them take turns.
            let slack = max(0.1, 3 / strip)
            if position > CGFloat(current.index - 1) - slack, position < CGFloat(current.index) + slack {
                index = current.index
            }
        }
        let focus = Focus(position: position, level: level, index: index, ceiling: highest)
        guard
            isInColumn(point, upTo: highest) || point.y > highest && isOnCard(point, focus: focus)
        else { return nil }
        return focus
    }

    /// Whether `point` is on the card that is out, or between it and the
    /// edge of the screen.
    func isOnCard(_ point: CGPoint, focus: Focus) -> Bool {
        var card = outFrame(at: focus.index, focus: focus).insetBy(dx: -Self.slack, dy: -Self.slack)
        card.size.width = card.maxX - area.minX
        card.origin.x = area.minX
        return card.contains(point)
    }

    /// Whether `point` is on any of the cards, or in the column. The corner
    /// of the screen around the newest card belongs to it.
    func contains(_ point: CGPoint, focus: Focus?) -> Bool {
        let corner = CGRect(x: area.minX, y: area.minY, width: front.maxX - area.minX, height: front.maxY - area.minY)
        return corner.insetBy(dx: -Self.slack, dy: -Self.slack).contains(point)
            || isInColumn(point, upTo: max(top, focus?.ceiling ?? top))
            || focus.map { isOnCard(point, focus: $0) } == true
    }

    /// How much of a move counts as one along the column: none of it when it
    /// is nearly level, all of it when it is steep, and a part in between,
    /// so that a slanted one is not held up.
    private static func steepness(from start: CGPoint, to end: CGPoint) -> CGFloat {
        let across = abs(end.x - start.x)
        guard across > 0 else { return 1 }
        return min(max((abs(end.y - start.y) / across - 0.35) / 0.45, 0), 1)
    }

    /// Whether the pointer moves sideways rather than along the column.
    static func isSideways(from start: CGPoint, to end: CGPoint) -> Bool {
        let across = abs(end.x - start.x)
        return across > 0 && abs(end.y - start.y) * 1.5 <= across
    }
}
