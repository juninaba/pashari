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
        var index: Int { Int(position) + 1 }
        /// How far the pointer is from the card's middle, from -0.5 to 0.5.
        fileprivate var offset: CGFloat { position - position.rounded(.down) - 0.5 }
        /// The place in the column that swells most. It lingers at the
        /// middle of a card and hurries from one to the next, so that cards
        /// seem to cling to the pointer.
        fileprivate var crest: CGFloat { position.rounded(.down) + offset / 2 + 2 * offset * offset * offset }

        /// The same place on another card.
        func moved(to index: Int) -> Focus {
            Focus(position: CGFloat(index - 1) + position - position.rounded(.down), level: level)
        }
    }

    /// How large the cards in the column are at rest, compared to a full one.
    private static let restingScale: CGFloat = 0.34
    /// Next to the card that is out, the others get no larger than this.
    private static let largestScale: CGFloat = 0.8
    /// How far the wave reaches, in cards.
    private static let reach: CGFloat = 2.6
    /// How much of a card shows at rest: at most, and at least, however many
    /// there are.
    private static let strips: ClosedRange<CGFloat> = 16...58
    /// How far past its edge a card holds on to the pointer, in cards.
    private static let stickiness: CGFloat = 0.18
    /// The pointer counts as on something this far around it.
    static let slack: CGFloat = 6
    /// Moving up and down goes through the cards over this part of their
    /// width. Farther right, the pointer can move freely on the one that is
    /// out.
    private static let laneWidth: CGFloat = 104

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

    /// Where the pointer goes through the cards, with the edge of the screen
    /// next to it: along the edge is the easiest way.
    private var column: CGRect {
        guard olderCount > 0 else { return .null }
        return CGRect(
            x: area.minX,
            y: front.maxY,
            width: front.minX + Self.fullSize.width + Self.slack - area.minX,
            height: top - front.maxY
        )
    }

    /// Everything the cards may cover, wherever the pointer is.
    var bounds: CGRect {
        guard olderCount > 0 else { return front }
        let highest = min(top + Self.outHeight + Self.tileSize.height, area.maxY - ThumbnailLayout.margin)
        return front.union(CGRect(
            x: front.minX,
            y: front.minY,
            width: Self.fullSize.width,
            height: max(highest - front.minY, 0)
        ))
    }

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
        var level = restingLevel(at: CGFloat(index - 1))
        if let focus {
            let distance = CGFloat(index - 1) - focus.crest
            let swelling = pow(Self.swelling(at: distance), 1.5)
            scale = max(resting, min(resting + (1 - resting) * swelling, Self.largestScale))
            level = focus.level + distance * strip + push(at: distance)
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

    /// How far a card makes way for the one that is out. That one stands on
    /// the pointer's level, so there is more of it above than below.
    private func push(at distance: CGFloat) -> CGFloat {
        let up = Self.outHeight + Self.tileSize.height / 4 - strip * 2
        let down = max(0, (60 - strip) * 1.2)
        let near = max(0, 1 - abs(distance) / 2.2)
        let share = 1 - near * near * near
        return distance > 0 ? up * share : -down * share
    }

    /// The card at `index` at its full size, its buttons at the pointer. It
    /// gives way a little as the pointer moves on to the next card.
    func outFrame(at index: Int, focus: Focus) -> CGRect {
        let size = sizes[index]
        let y = focus.level - ThumbnailLayout.toolbarHeight / 2 - focus.offset * 16
        let highest = area.maxY - ThumbnailLayout.margin - size.height
        return CGRect(
            x: front.minX,
            y: max(min(y, highest), front.maxY + Self.slack),
            width: size.width,
            height: size.height
        )
    }

    /// The middle of the card at `index` in the column, for a pointer there.
    func focus(on index: Int) -> Focus {
        let position = CGFloat(index - 1)
        return Focus(position: position + 0.5, level: restingLevel(at: position))
    }

    // MARK: - Pointer

    /// What `point` is at in the column. Above it, but still on the last
    /// card at its full size, that is the last card.
    ///
    /// The `current` card holds on a little past its edge: a hand that is not
    /// quite still there must not make two cards take turns.
    func focus(at point: CGPoint, current: Focus? = nil) -> Focus? {
        guard olderCount > 0 else { return nil }
        var position = (point.y - restingLevel(at: -0.5)) / strip
        if let current {
            let first = CGFloat(current.index - 1)
            if position > first - Self.stickiness, position < first + 1 + Self.stickiness {
                position = min(max(position, first), first + 0.999)
            }
        }
        let focus = Focus(
            position: min(max(position, 0), CGFloat(olderCount) - 0.001),
            level: min(point.y, top)
        )
        guard column.contains(point) || point.y >= top && isOnCard(point, focus: focus) else { return nil }
        return focus
    }

    /// Whether `point` is where moving up and down goes through the cards.
    func isInLane(_ point: CGPoint) -> Bool {
        point.x < front.minX + Self.laneWidth
    }

    /// Whether `point` is on the card that is out.
    func isOnCard(_ point: CGPoint, focus: Focus) -> Bool {
        outFrame(at: focus.index, focus: focus).insetBy(dx: -Self.slack, dy: -Self.slack).contains(point)
    }

    /// Whether `point` is level with the buttons of the card that is out.
    func isAtButtons(_ point: CGPoint, focus: Focus) -> Bool {
        let bottom = outFrame(at: focus.index, focus: focus).minY
        return point.y >= bottom - Self.slack && point.y <= bottom + ThumbnailLayout.toolbarHeight
    }

    /// Whether `point` is on any of the cards, or in the column.
    /// The corner of the screen around the newest card belongs to it.
    func contains(_ point: CGPoint, focus: Focus?) -> Bool {
        let corner = CGRect(x: area.minX, y: area.minY, width: front.maxX - area.minX, height: front.maxY - area.minY)
        return corner.insetBy(dx: -Self.slack, dy: -Self.slack).contains(point)
            || column.contains(point)
            || focus.map { isOnCard(point, focus: $0) } == true
    }

    /// Whether the pointer moves sideways rather than along the column.
    static func isSideways(from start: CGPoint, to end: CGPoint) -> Bool {
        let across = abs(end.x - start.x)
        return across > 0 && abs(end.y - start.y) * 1.5 <= across
    }
}
