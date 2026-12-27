import CoreGraphics

/// Where the cards go while the pile is spread out, in AppKit screen
/// coordinates (y grows upwards).
///
/// The newest card stays where it is. The older ones stand above it in a
/// narrow tray along the edge of the screen, small, newest at the bottom,
/// each showing at least a strip of its top. The one the pointer is at comes
/// out of the tray to the right, at its full size, and its neighbours swell
/// a little: moving along the tray sends a wave through it.
///
/// Which card the pointer is at depends on the strips alone, and those never
/// move while the pointer does. So no card can slip away from under it.
struct ThumbnailSpread {
    /// How much the older cards are scaled down: as little as there is room
    /// for.
    static let tileScales: ClosedRange<CGFloat> = 0.36...0.5
    /// The least that shows of a card, however many there are: still easy to
    /// point at.
    static let minimumStrip: CGFloat = 20
    static let trayPadding: CGFloat = 6
    /// Between a tile and the next, when there is room for whole tiles.
    private static let tileSpacing: CGFloat = 8
    /// Between the swollen cards and the one that has come out of the tray.
    static let gap: CGFloat = 10
    /// How much larger the cards next to the one that is out are, then the
    /// ones after them, and so on. They reach out of the tray, as icons do
    /// out of the Dock.
    private static let swelling: [CGFloat] = [1.32, 1.16, 1.06]
    /// The pointer counts as on something this far around it.
    static let slack: CGFloat = 6

    let front: CGRect
    /// Null when there are no older cards.
    let tray: CGRect
    private let sizes: [CGSize]
    private let area: CGRect
    private let tile: CGSize
    private let strip: CGFloat

    /// `cardSizes` start with the newest card.
    init?(cardSizes: [CGSize], in area: CGRect) {
        guard let first = cardSizes.first else { return nil }
        sizes = cardSizes
        self.area = area
        front = ThumbnailLayout.frontFrame(for: first, in: area)

        let count = CGFloat(cardSizes.count - 1)
        guard count > 0 else {
            tray = .null
            tile = .zero
            strip = 0
            return
        }
        let room = Self.tilesRoom(aboveCardOfHeight: first.height, in: area)
        let largest = Self.tileSize(scale: 1)
        let scale = min(
            max((room / count - Self.tileSpacing) / largest.height, Self.tileScales.lowerBound),
            Self.tileScales.upperBound
        )
        tile = Self.tileSize(scale: scale)
        strip = count > 1
            ? min(tile.height + Self.tileSpacing, max((room - tile.height) / (count - 1), 1))
            : tile.height
        tray = CGRect(
            x: front.minX,
            y: front.maxY + ThumbnailLayout.spacing,
            width: tile.width + Self.trayPadding * 2,
            height: tile.height + strip * (count - 1) + Self.trayPadding * 2
        )
    }

    /// The size of the largest card scaled by `scale`.
    static func tileSize(scale: CGFloat) -> CGSize {
        let card = ThumbnailLayout.cardSize(for: ThumbnailLayout.maximumPreviewSize)
        return CGSize(width: card.width * scale, height: card.height * scale)
    }

    /// The height there is for tiles in the tray above a newest card of
    /// `height`.
    static func tilesRoom(aboveCardOfHeight height: CGFloat, in area: CGRect) -> CGFloat {
        area.height - ThumbnailLayout.margin * 2 - height - ThumbnailLayout.spacing - trayPadding * 2
    }

    // MARK: - Cards

    /// Where the card at `index` goes while the one at `pulled` is out.
    func placement(at index: Int, pulled: Int?) -> ThumbnailLayout.Placement {
        guard index > 0 else { return .init(frame: front) }
        guard index != pulled else { return .init(frame: pulledFrame(at: index)) }
        let size = sizes[index]
        // Small cards need not shrink as much as large ones.
        var scale = min(tile.width / size.width, tile.height / size.height, 1)
        if let pulled {
            let distance = abs(index - pulled)
            if distance <= Self.swelling.count {
                scale *= Self.swelling[distance - 1]
            }
        }
        // The strip that shows is a card's top, so that is what stays put.
        let shown = CGSize(width: size.width * scale, height: size.height * scale)
        // Only the lowest one, which shows whole, rather grows upwards than
        // behind the newest card.
        let bottom = max(stripTop(at: index) - shown.height, index == 1 ? tray.minY + Self.trayPadding : -.infinity)
        let center = CGPoint(
            x: tray.minX + Self.trayPadding + shown.width / 2,
            y: bottom + shown.height / 2
        )
        return .init(
            frame: CGRect(
                x: center.x - size.width / 2,
                y: center.y - size.height / 2,
                width: size.width,
                height: size.height
            ),
            scale: scale
        )
    }

    /// The card at `index` out of the tray. Its buttons are level with its
    /// strip, as far as the screen allows: straight to the right from where
    /// the pointer is.
    func pulledFrame(at index: Int) -> CGRect {
        let size = sizes[index]
        let level = stripMiddle(at: index) - ThumbnailLayout.toolbarHeight / 2
        let highest = area.maxY - ThumbnailLayout.margin - size.height
        return CGRect(
            x: swollenEdge + Self.gap,
            y: max(min(level, highest), tray.minY),
            width: size.width,
            height: size.height
        )
    }

    /// Everything the cards may cover, whichever is out.
    var bounds: CGRect {
        sizes.indices.dropFirst().reduce(front.union(tray)) { $0.union(pulledFrame(at: $1)) }
    }

    /// How far to the right the cards in the tray reach at most.
    private var swollenEdge: CGFloat {
        (tray.minX + Self.trayPadding + tile.width * Self.swelling[0]).rounded(.up)
    }

    private func stripTop(at index: Int) -> CGFloat {
        tray.minY + Self.trayPadding + tile.height + strip * CGFloat(index - 1)
    }

    /// The middle of the part that shows of the card at `index`. The first
    /// one in the tray shows whole.
    func stripMiddle(at index: Int) -> CGFloat {
        stripTop(at: index) - (index == 1 ? tile.height : strip) / 2
    }

    // MARK: - Pointer

    /// The tray with the cards that swell out of it, and the edge of the
    /// screen next to it: throwing the pointer against the edge is the
    /// easiest way to get there.
    var trayReach: CGRect {
        guard !tray.isNull else { return .null }
        return CGRect(
            x: area.minX,
            y: tray.minY - Self.slack,
            width: swollenEdge - area.minX,
            height: tray.height + Self.slack * 2
        )
    }

    /// The card whose strip `point` is level with, if it is on the tray.
    func index(at point: CGPoint) -> Int? {
        guard trayReach.contains(point) else { return nil }
        let above = point.y - stripTop(at: 1)
        guard above > 0 else { return 1 }
        return min(1 + Int((above / strip).rounded(.up)), sizes.count - 1)
    }

    /// Whether `point` is on the card at `index`, out of the tray, or on the
    /// way across the gap.
    func isOnPulledCard(_ point: CGPoint, at index: Int) -> Bool {
        pulledFrame(at: index).insetBy(dx: -Self.gap, dy: -Self.slack).contains(point)
    }

    /// Whether `point` is on any of the cards or the tray.
    func contains(_ point: CGPoint, pulled: Int?) -> Bool {
        front.insetBy(dx: -Self.slack, dy: -Self.slack).contains(point)
            || trayReach.contains(point)
            || pulled.map { isOnPulledCard(point, at: $0) } == true
    }

    /// Whether the pointer, moving from `start` to `end`, is on its way to
    /// the card on the right rather than along the tray. The strips it
    /// crosses on such a way must not change the card.
    static func isHeadingRight(from start: CGPoint, to end: CGPoint) -> Bool {
        let across = end.x - start.x
        return across > 0 && abs(end.y - start.y) <= across * 1.5
    }
}
