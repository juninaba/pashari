import AppKit

/// The thumbnails on one display, in the bottom-left corner of its visible
/// area.
///
/// One capture shows as a single card. More pile up behind the newest
/// one, like photos dropped on a desk, with a badge saying how many there
/// are. When the pointer rests on the pile, it spreads out: the newest card
/// stays, and the older ones stand small in a column above it, which swells
/// around the pointer (see `ThumbnailSpread`). The card at the pointer is
/// there to use. Once the pointer has left, the cards pile up again.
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
    /// The card at the pointer, at its full size in the column.
    private(set) weak var outCard: ThumbnailCardView?
    private var focus: ThumbnailSpread.Focus?
    /// Whether the card at the pointer shows its buttons: once the pointer
    /// has come to rest there or goes along them. While it runs through the
    /// cards, only the photos show.
    private var areButtonsShown = false
    private var buttonsTimer: Timer?
    /// How long the pointer has to rest until the buttons show.
    static let buttonsDelay: TimeInterval = 0.08
    /// How high the pointer was when the buttons came.
    private var buttonsLevel: CGFloat = 0
    /// How far it has gone sideways without a turn.
    private var travelAcross: CGFloat = 0
    private var lastPointer: CGPoint?
    /// Where cards with a note such as "Copied" stay until they go.
    private var noteFrames: [ObjectIdentifier: CGRect] = [:]
    private var displayLink: CADisplayLink?
    private var lastFrameTime: CFTimeInterval?
    private var hasFeedback: Bool { cards.contains(where: \.showsFeedback) }

    /// The card whose photo took the first press of what may become a
    /// double-click.
    private weak var firstPressedCard: ThumbnailCardView?
    /// The card whose photo took both presses of a double-click.
    private weak var doublePressedCard: ThumbnailCardView?

    private var hoverArea: NSTrackingArea?
    private var isPointerInside = false
    private var hoverTimer: Timer?
    /// Where the pointer is, in screen coordinates. Tests put it elsewhere.
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    /// Called once no visible or fading cards remain and the window is ordered out.
    var onEmpty: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Sends a click to the card that shows under the pointer. While cards
    /// glide to new places their see-through views are there already, so
    /// the plain hit test could reach another card's button, such as Close
    /// on a card that has not arrived yet.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let point = convert(point, from: superview)
        if let outCard, let laidOut = outCard.laidOutPoint(forShownPoint: point) {
            return outCard.hitTest(laidOut)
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
            card.previewView.onDragEnd = { [weak self, weak card] in
                card?.refreshHover()
                self?.updateHoverTracking()
            }
            card.previewView.onClick = { [weak self, weak card] in
                guard let self, let card, card === doublePressedCard else { return }
                doublePressedCard = nil
                card.open()
            }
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
        keepFocus()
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
        noteFrames[ObjectIdentifier(card)] = nil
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

    // MARK: - Double-clicks

    /// Looks at which photo shows under each press of the mouse, before the
    /// views get it. The click count alone does not tell whether a photo was
    /// double-clicked: another one may have come under the pointer since the
    /// first press. AppKit gives the second one to the view that took the
    /// first, wherever that is now, or, if it has gone, to the next one.
    func notePress(_ event: NSEvent) {
        let card = event.modifierFlags.contains(.control) ? nil : photo(at: event.locationInWindow)
        doublePressedCard = event.clickCount == 2 && card === firstPressedCard ? card : nil
        firstPressedCard = event.clickCount == 1 ? card : nil
    }

    /// The card whose photo, not one of its buttons, shows at `location` in
    /// the window. None does where a card is fading away: that is the one
    /// the user sees there, not the card coming up under it.
    private func photo(at location: NSPoint) -> ThumbnailCardView? {
        let point = convert(location, from: nil)
        let isOnLeavingCard = subviews.contains {
            ($0 as? ThumbnailCardView)?.leavingFrame?.contains(point) == true
        }
        guard !isOnLeavingCard, let hit = hitTest(superview?.convert(location, from: nil) ?? location) else {
            return nil
        }
        return cards.first { $0.previewView === hit }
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

    private var outIndex: Int? {
        guard let outCard else { return nil }
        return cards.firstIndex { $0 === outCard }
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
            [ThumbnailSpread(cardSizes: sizes, in: area)?.bounds(from: focus) ?? .null]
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
        placeCards(animated: animated, arriving: arriving)
    }

    private func placeCards(animated: Bool, arriving: [ThumbnailCardView] = [], clinging: Bool = false) {
        let spread = spread
        let pile = spread == nil ? ThumbnailLayout.pilePlacements(for: cards.map(\.frame.size), in: area) : []
        let origin = origin
        for (index, card) in cards.enumerated() {
            let isOut = card === outCard
            let isArriving = arriving.contains { $0 === card }
            var placement: ThumbnailLayout.Placement
            if let spread {
                placement = spread.placement(at: index, focus: focus)
                if card.showsFeedback, index > 0 {
                    // The note covers the views, not the photo, and needs its
                    // full size to read.
                    let id = ObjectIdentifier(card)
                    let frame = noteFrames[id] ?? spread.outFrame(at: index, focus: focus ?? spread.focus(on: index))
                    noteFrames[id] = frame
                    placement = .init(frame: frame)
                }
            } else {
                placement = pile[index]
            }
            placement.frame = placement.frame.offsetBy(dx: -origin.x, dy: -origin.y)
            card.place(
                at: placement,
                movingViews: placement.scale == 1,
                grip: isOut,
                clinging: isOut && clinging,
                animated: animated && !isArriving && !card.showsFeedback
            )
            let height: CGFloat = isOut ? 2 : index > 0 && card.showsFeedback ? 1 : 0
            if card.layer?.zPosition != height {
                CALayer.withoutAnimation { card.layer?.zPosition = height }
            }
            if isArriving, !card.showsFeedback {
                if index == 0 { card.popIn() } else { card.fadeIn() }
            }
            card.showsButtons = index == 0 || isOut && areButtonsShown
            card.isQuiet = index == 0
            let showsCount = index == 0 && !isSpread && pendingCount > 1
            card.setBadgeCount(showsCount ? pendingCount : nil, animated: animated)
        }
        startMoving()
    }

    // MARK: - Moving

    /// Lets the cards glide to their places, frame by frame, until all have
    /// arrived.
    private func startMoving() {
        guard displayLink == nil, window != nil else { return }
        lastFrameTime = nil
        let link = displayLink(target: self, selector: #selector(advanceCards))
        // Goes on while a button follows the mouse or a menu is open.
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// The link holds on to this view, so it must go once it is not needed.
    private func stopMoving() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func advanceCards(_ link: CADisplayLink) {
        let time = link.targetTimestamp - (lastFrameTime ?? link.timestamp)
        lastFrameTime = link.targetTimestamp
        // After a pause, go on from where the cards were.
        let step = min(max(time, 0), 1.0 / 30)
        var isMoving = false
        for card in cards where card.advance(by: step) {
            isMoving = true
        }
        if !isMoving {
            stopMoving()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopMoving()
        }
    }

    // MARK: - Spreading out and piling up

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateHoverTracking()
    }

    /// Watches the pointer over the cards as they lie now, the pile or the
    /// newest card and the column.
    private func updateHoverTracking() {
        guard cards.count > 1, let window else {
            stopTracking()
            setPointerInside(false)
            return
        }
        let onScreen = spread?.bounds(from: focus) ?? pileBounds
        // The column can also be reached along the edge of the screen.
        let reach = onScreen.union(CGRect(x: area.minX, y: area.minY, width: 0, height: onScreen.height))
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
    /// what it is at in the column.
    private func followPointer() {
        guard cards.count > 1 else { return }
        let pointer = pointerLocation()
        let previous = lastPointer ?? pointer
        lastPointer = pointer
        guard let spread else {
            setPointerInside(pileBounds.contains(pointer))
            return
        }
        setPointerInside(spread.contains(pointer, focus: focus))
        // A card must stay where it is while it is dragged or has its menu
        // open.
        if let outCard, outCard.previewView.isDragging || outCard.isShowingMenu { return }

        // The newest card's edge gives a little, as those in the column do.
        let front = focus == nil ? spread.front : spread.front.insetBy(dx: 0, dy: ThumbnailSpread.slack)
        if front.contains(pointer) {
            setFocus(nil)
        } else if let next = spread.focus(at: pointer, from: previous, current: focus) {
            updateButtons(from: previous, to: pointer, isNewCard: next.index != focus?.index)
            setFocus(next)
        }
    }

    /// Hides the buttons while the pointer runs up or down, and shows them
    /// when it rests or turns to them.
    private func updateButtons(from previous: CGPoint, to pointer: CGPoint, isNewCard: Bool) {
        let isSideways = ThumbnailSpread.isSideways(from: previous, to: pointer)
        travelAcross = isSideways ? travelAcross + abs(pointer.x - previous.x) : 0
        if isSideways {
            // The way along the buttons need not be quite level.
            buttonsLevel += pointer.y - previous.y
        }
        if isNewCard || areButtonsShown && abs(pointer.y - buttonsLevel) > ThumbnailSpread.slack {
            areButtonsShown = false
            outCard?.showsButtons = false
            showButtonsSoon()
        } else if !areButtonsShown {
            if travelAcross >= 8 {
                showButtons()
            } else if !isSideways, pointer.y != previous.y {
                showButtonsSoon()
            }
        }
    }

    private func showButtonsSoon() {
        buttonsTimer?.invalidate()
        let timer = Timer(timeInterval: Self.buttonsDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.showButtons() }
        }
        RunLoop.main.add(timer, forMode: .common)
        buttonsTimer = timer
    }

    private func showButtons() {
        buttonsTimer?.invalidate()
        buttonsLevel = lastPointer?.y ?? 0
        areButtonsShown = true
        outCard?.showsButtons = true
    }

    private func setFocus(_ newFocus: ThumbnailSpread.Focus?) {
        guard newFocus != focus else { return }
        let previous = outCard
        focus = newFocus
        outCard = newFocus.map { cards[$0.index] }
        placeCards(animated: true, clinging: outCard === previous)
    }

    /// Keeps the card at the pointer there when cards come or go. If that
    /// very card has gone, the next one takes its place, its buttons in the
    /// same spot: one click after the other clears the column.
    private func keepFocus() {
        guard let focus else { return }
        let index = outIndex ?? min(focus.index, cards.count - 1)
        guard isSpread, index > 0 else {
            self.focus = nil
            outCard = nil
            return
        }
        self.focus = focus.moved(to: index)
        outCard = cards[index]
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
            focus = nil
            outCard = nil
            buttonsTimer?.invalidate()
        }
        layoutCards(animated: true)
    }
}
