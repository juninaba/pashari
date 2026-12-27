import AppKit
import QuartzCore

/// The thumbnails on one display, in the bottom-left corner of its visible
/// area.
///
/// One capture shows as a single card. More pile up behind the newest
/// one, like photos dropped on a desk, with a badge saying how many there
/// are. When the pointer rests on the pile, it spreads out: the newest card
/// stays, and the older ones stand in a tray above it. The one the pointer
/// is at comes out of the tray, where it can be used (see
/// `ThumbnailSpread`). Once the pointer has left, the cards pile up again.
final class ThumbnailStackView: NSView {
    /// How long the pointer has to rest on the pile before it spreads out,
    /// so that merely passing over the corner does not set it off.
    static let spreadDelay: TimeInterval = 0.12
    /// How long after the pointer has left the cards pile up again.
    static let pileDelay: TimeInterval = 0.4
    /// Room around the cards for their shadows, their badge and the corners
    /// of turned cards.
    static let outset: CGFloat = 28

    /// Newest first. Cards that are fading away are no longer included.
    private(set) var cards: [ThumbnailCardView] = []
    private(set) var isSpread = false
    private var pendingCount = 0
    /// The display's visible frame, in screen coordinates.
    private var area = CGRect.zero
    private var leavingCount = 0
    /// The card that is out of the tray.
    private(set) weak var pulledCard: ThumbnailCardView?
    /// Where the card that was out stood, when it goes away: the next one
    /// takes its place.
    private var vacatedIndex: Int?
    private var lastPointer: CGPoint?
    private let tray = CALayer()
    /// Marks the strip of the card that is out.
    private let marker = CALayer()
    private var hasFeedback: Bool { cards.contains(where: \.showsFeedback) }

    private var hoverArea: NSTrackingArea?
    private var isPointerInside = false
    private var hoverTimer: Timer?
    /// Where the pointer is, in screen coordinates. Tests put it elsewhere.
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    /// Called once no visible or fading cards remain and the window is ordered out.
    var onEmpty: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        CALayer.withoutAnimation {
            tray.backgroundColor = ThumbnailStyle.tray
            tray.borderColor = ThumbnailStyle.trayEdge
            tray.borderWidth = 0.5
            tray.cornerRadius = ThumbnailStyle.cornerRadius
            tray.cornerCurve = .continuous
            tray.opacity = 0
            tray.zPosition = -1
            marker.backgroundColor = ThumbnailStyle.badge
            marker.cornerRadius = 2
            marker.opacity = 0
            tray.addSublayer(marker)
        }
        layer?.addSublayer(tray)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ThumbnailStackView is created in code only")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Sends a click to the card that shows under the pointer. While cards
    /// glide to new places their see-through views are there already, so
    /// the plain hit test could reach another card's button, such as Close
    /// on a card that has not arrived yet.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let point = convert(point, from: superview)
        if let pulledCard, let laidOut = pulledCard.laidOutPoint(forShownPoint: point) {
            return pulledCard.hitTest(laidOut)
        }
        // A card's strip in the tray stands for the card: it can be dragged
        // from there, and has its menu.
        if let pulledCard, let spread, spread.trayReach.contains(onScreen(point)) {
            return pulledCard.isLeaving || pulledCard.showsFeedback ? self : pulledCard.previewView
        }
        for case let card as ThumbnailCardView in subviews.reversed() {
            if let laidOut = card.laidOutPoint(forShownPoint: point) {
                // Of the others, only the newest card is for use. An older
                // one's button can stick out from under it with its icon
                // hidden; a click there spreads the pile out instead.
                return card === cards.first ? card.hitTest(laidOut) : self
            }
        }
        return bounds.contains(point) ? self : nil
    }

    /// Shows `newCards` (newest first) in the corner of `area`, the
    /// display's visible frame. `pendingCount` is how many captures there are
    /// on this display, including those waiting for room.
    func show(_ newCards: [ThumbnailCardView], pendingCount: Int, in area: CGRect) {
        for card in cards where !newCards.contains(where: { $0 === card }) {
            card.removeFromSuperview()
        }
        let arriving = newCards.filter { $0.superview !== self }
        for card in arriving {
            // The pointer may have left during the drag without a word: no
            // exit comes while the mouse button is down.
            card.previewView.onDragEnd = { [weak self] in self?.updateHoverTracking() }
            card.onMenuEnd = { [weak self] in self?.updateHoverTracking() }
        }
        // Newer cards lie on top of older ones.
        for (index, card) in newCards.enumerated() where card.superview !== self {
            if let newer = newCards[..<index].last(where: { $0.superview === self }) {
                addSubview(card, positioned: .below, relativeTo: newer)
            } else {
                addSubview(card)
            }
        }

        let isSameArea = area == self.area
        cards = newCards
        self.pendingCount = pendingCount
        self.area = area
        if hasFeedback {
            isSpread = true
        } else if cards.count < 2 {
            isSpread = false
        }
        if let vacatedIndex {
            pullNextCard(at: vacatedIndex)
            self.vacatedIndex = nil
        }
        layoutCards(animated: isSameArea && window?.isVisible == true, arriving: arriving)

        if !cards.isEmpty {
            window?.orderFrontRegardless()
        } else if leavingCount == 0 {
            window?.orderOut(nil)
            onEmpty?()
        }
    }

    /// Fades `card` away where it is. The other cards close the gap when
    /// `show` is called next.
    func dismiss(_ card: ThumbnailCardView) {
        if card === pulledCard {
            vacatedIndex = cards.firstIndex { $0 === card }
            pulledCard = nil
        }
        cards.removeAll { $0 === card }
        guard card.superview === self else { return }
        leavingCount += 1
        card.fadeOut { [weak self, weak card] in
            card?.removeFromSuperview()
            guard let self else { return }
            leavingCount -= 1
            guard leavingCount == 0 else { return }
            if cards.isEmpty {
                window?.orderOut(nil)
                onEmpty?()
            } else {
                fitWindow()
            }
        }
    }

    // MARK: - Layout

    /// The window's bottom-left corner. It stays put, and with it the
    /// cards, while the window grows and shrinks.
    private var origin: CGPoint {
        CGPoint(x: area.minX - Self.outset, y: area.minY - Self.outset)
    }

    private var spread: ThumbnailSpread? {
        guard isSpread, cards.count > 1 else { return nil }
        return ThumbnailSpread(cardSizes: cards.map(\.frame.size), in: area)
    }

    private var pulledIndex: Int? {
        guard let pulledCard else { return nil }
        return cards.firstIndex { $0 === pulledCard }
    }

    /// `point`, in this view, on the screen.
    private func onScreen(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x + origin.x, y: point.y + origin.y)
    }

    /// Makes the window big enough for the cards both piled up and spread
    /// out, so that it stays the same while they move, and for where they
    /// still show while gliding to new places. While cards fade away, it
    /// only grows: shrinking would cut them off.
    private func fitWindow() {
        guard let window, !cards.isEmpty else { return }
        let sizes = cards.map(\.frame.size)
        let shown = cards.map { $0.shownFrame.offsetBy(dx: origin.x, dy: origin.y) }
        let covered = (
            [ThumbnailSpread(cardSizes: sizes, in: area)?.bounds ?? .null]
                + ThumbnailLayout.pilePlacements(for: sizes, in: area).map(\.frame)
                + shown
        ).reduce(CGRect.null) { $0.union($1) }
        var frame = CGRect(
            x: origin.x,
            y: origin.y,
            width: covered.maxX + Self.outset - origin.x,
            height: covered.maxY + Self.outset - origin.y
        )
        if leavingCount > 0, window.frame.origin == frame.origin {
            frame = frame.union(window.frame)
        }
        if window.frame != frame {
            window.setFrame(frame, display: false)
        }
    }

    private func layoutCards(animated: Bool, arriving: [ThumbnailCardView] = []) {
        defer { updateHoverTracking() }
        guard !cards.isEmpty else { return }
        fitWindow()

        let spread = spread
        let pile = ThumbnailLayout.pilePlacements(for: cards.map(\.frame.size), in: area)
        let pulled = pulledIndex
        let origin = origin
        for (index, card) in cards.enumerated() {
            // A note such as "Copied" is not part of the photo, and needs its
            // full size to read: its card is out of the tray too.
            let isOut = index == pulled || card.showsFeedback
            var placement = spread?.placement(at: index, pulled: isOut ? index : pulled) ?? pile[index]
            placement.frame = placement.frame.offsetBy(dx: -origin.x, dy: -origin.y)
            let isArriving = arriving.contains { $0 === card }
            card.place(at: placement, animated: animated && !isArriving && !card.showsFeedback)
            CALayer.withoutAnimation {
                card.layer?.zPosition = index == pulled ? 2 : index > 0 && card.showsFeedback ? 1 : 0
            }
            if isArriving, !card.showsFeedback {
                if index == 0 { card.popIn() } else { card.fadeIn() }
            }
            card.showsButtons = index == 0 || index == pulled
            let showsCount = index == 0 && !isSpread && pendingCount > 1
            card.setBadgeCount(showsCount ? pendingCount : nil, animated: animated)
        }
        layoutTray(for: spread, pulled: pulled, animated: animated)
    }

    private func layoutTray(for spread: ThumbnailSpread?, pulled: Int?, animated: Bool) {
        CATransaction.begin()
        defer { CATransaction.commit() }
        CATransaction.setAnimationDuration(0.2)
        CATransaction.setDisableActions(!animated)
        tray.opacity = spread == nil ? 0 : 1
        marker.opacity = spread == nil || pulled == nil ? 0 : 1
        guard let spread else { return }
        let origin = origin
        // Fading in or for less motion, it appears where it belongs.
        let glides = animated && !ThumbnailMotion.isReduced
        func put(_ layer: CALayer, at frame: CGRect, glides: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(!glides)
            layer.frame = frame
            CATransaction.commit()
        }
        put(tray, at: spread.tray.offsetBy(dx: -origin.x, dy: -origin.y), glides: glides && isTrayShown)
        if let pulled {
            put(
                marker,
                at: CGRect(
                    x: spread.tray.width - 5,
                    y: spread.stripMiddle(at: pulled) - spread.tray.minY - 9,
                    width: 4,
                    height: 18
                ),
                glides: glides && isMarkerShown
            )
        }
    }

    private var isTrayShown: Bool { (tray.presentation()?.opacity ?? 0) > 0 }
    private var isMarkerShown: Bool { isTrayShown && (marker.presentation()?.opacity ?? 0) > 0 }

    // MARK: - Spreading out and piling up

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateHoverTracking()
    }

    /// Watches the pointer over the cards as they lie now, the pile or the
    /// newest card and the tray.
    private func updateHoverTracking() {
        guard cards.count > 1, let window else {
            stopTracking()
            setPointerInside(false)
            return
        }
        let onScreen = spread?.bounds ?? pileBounds
        // The tray can also be reached along the edge of the screen.
        let reach = onScreen.union(CGRect(x: area.minX, y: onScreen.minY, width: 0, height: onScreen.height))
        let rect = reach.insetBy(dx: -6, dy: -6).offsetBy(dx: -origin.x, dy: -origin.y)
        if hoverArea?.rect != rect {
            stopTracking()
            var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeAlways]
            if rect.contains(convert(window.convertPoint(fromScreen: pointerLocation()), from: nil)) {
                options.insert(.assumeInside)
            }
            let area = NSTrackingArea(rect: rect, options: options, owner: self)
            addTrackingArea(area)
            hoverArea = area
        }
        followPointer()
    }

    private func stopTracking() {
        if let hoverArea {
            removeTrackingArea(hoverArea)
            self.hoverArea = nil
        }
    }

    private var pileBounds: CGRect {
        ThumbnailLayout.pilePlacements(for: cards.map(\.frame.size), in: area)
            .map(\.frame)
            .reduce(CGRect.null) { $0.union($1) }
            .insetBy(dx: -ThumbnailSpread.slack, dy: -ThumbnailSpread.slack)
    }

    /// Looks at where the pointer is now: whether it is on the cards, and
    /// which one should be out of the tray.
    private func followPointer() {
        guard cards.count > 1 else { return }
        let pointer = pointerLocation()
        let previous = lastPointer ?? pointer
        lastPointer = pointer
        guard let spread else {
            setPointerInside(pileBounds.contains(pointer))
            return
        }
        let pulled = pulledIndex
        setPointerInside(spread.contains(pointer, pulled: pulled))
        // A card must stay where it is while it is dragged or has its menu
        // open.
        if let pulledCard, pulledCard.previewView.isDragging || pulledCard.isShowingMenu { return }

        let next: Int?
        if let index = spread.index(at: pointer) {
            let isLeavingTray = ThumbnailSpread.isHeadingRight(from: previous, to: pointer)
            next = pulled != nil && isLeavingTray ? pulled : index
        } else if spread.front.contains(pointer) {
            next = nil
        } else {
            next = pulled
        }
        guard next != pulled else { return }
        pulledCard = next.map { cards[$0] }
        layoutCards(animated: true)
    }

    /// Lets the card that has moved up to `index` come out where another one
    /// has just gone, if the pointer is still there: one click after the
    /// other clears the tray.
    private func pullNextCard(at index: Int) {
        guard let spread else { return }
        let next = min(index, cards.count - 1)
        if next > 0, spread.isOnPulledCard(pointerLocation(), at: next) {
            pulledCard = cards[next]
        }
    }

    override func mouseEntered(with event: NSEvent) {
        followPointer()
    }

    override func mouseMoved(with event: NSEvent) {
        followPointer()
    }

    override func mouseExited(with event: NSEvent) {
        setPointerInside(false)
    }

    /// A click on the pile outside the newest card's buttons spreads it out
    /// at once.
    override func mouseDown(with event: NSEvent) {
        setSpread(true)
    }

    private func setPointerInside(_ inside: Bool) {
        let changed = inside != isPointerInside
        isPointerInside = inside
        guard cards.count > 1, inside != isSpread else {
            hoverTimer?.invalidate()
            hoverTimer = nil
            return
        }
        // AppKit asks for the tracking areas again now and then; that must
        // not put off a change already on its way.
        guard changed || hoverTimer == nil else { return }
        hoverTimer?.invalidate()
        let timer = Timer(
            timeInterval: inside ? Self.spreadDelay : Self.pileDelay,
            repeats: false
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hoverTimerFired() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func hoverTimerFired() {
        hoverTimer = nil
        // Spreading or piling under a drag or open menu would move the card it started from.
        if cards.contains(where: { $0.previewView.isDragging || $0.isShowingMenu }) {
            return
        }
        setSpread(isPointerInside)
    }

    func setSpread(_ spread: Bool) {
        guard cards.count > 1, spread != isSpread, spread || !hasFeedback else { return }
        isSpread = spread
        if !spread {
            pulledCard = nil
        }
        layoutCards(animated: true)
    }
}
