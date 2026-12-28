import AppKit

final class ThumbnailStackView: NSView {
    static let spreadDelay: TimeInterval = 0.12
    static let pileDelay: TimeInterval = 0.4
    static let outset: CGFloat = 28

    private(set) var cards: [ThumbnailCardView] = []
    private(set) var isSpread = false
    private var pendingCount = 0
    private var area = CGRect.zero
    private var leavingCount = 0
    private(set) weak var outCard: ThumbnailCardView?
    private var focus: ThumbnailSpread.Focus?
    private var areButtonsShown = false
    private var buttonsTimer: Timer?
    static let buttonsDelay: TimeInterval = 0.08
    private var buttonsLevel: CGFloat = 0
    private var travelAcross: CGFloat = 0
    private var lastPointer: CGPoint?
    private var noteFrames: [ObjectIdentifier: CGRect] = [:]
    private var displayLink: CADisplayLink?
    private var lastFrameTime: CFTimeInterval?
    private var hasFeedback: Bool { cards.contains(where: \.showsFeedback) }

    private weak var firstPressedCard: ThumbnailCardView?
    private weak var doublePressedCard: ThumbnailCardView?

    private var hoverArea: NSTrackingArea?
    private var isPointerInside = false
    private var hoverTimer: Timer?
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    var onEmpty: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let point = convert(point, from: superview)
        if let outCard, let laidOut = outCard.laidOutPoint(forShownPoint: point) {
            return outCard.hitTest(laidOut)
        }
        for case let card as ThumbnailCardView in subviews.reversed() {
            if let laidOut = card.laidOutPoint(forShownPoint: point) {
                return card === cards.first ? card.hitTest(laidOut) : self
            }
        }
        return bounds.contains(point) ? self : nil
    }

    func show(_ newCards: [ThumbnailCardView], pendingCount: Int, in area: CGRect) {
        for card in cards where !newCards.contains(where: { $0 === card }) {
            card.removeFromSuperview()
        }
        let arriving = newCards.filter { $0.superview !== self }
        for card in arriving {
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

    func notePress(_ event: NSEvent) {
        let card = event.modifierFlags.contains(.control) ? nil : photo(at: event.locationInWindow)
        doublePressedCard = event.clickCount == 2 && card === firstPressedCard ? card : nil
        firstPressedCard = event.clickCount == 1 ? card : nil
    }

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

    private func startMoving() {
        guard displayLink == nil, window != nil else { return }
        lastFrameTime = nil
        let link = displayLink(target: self, selector: #selector(advanceCards))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopMoving() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func advanceCards(_ link: CADisplayLink) {
        let time = link.targetTimestamp - (lastFrameTime ?? link.timestamp)
        lastFrameTime = link.targetTimestamp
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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateHoverTracking()
    }

    private func updateHoverTracking() {
        guard cards.count > 1, let window else {
            stopTracking()
            setPointerInside(false)
            return
        }
        let onScreen = spread?.bounds(from: focus) ?? pileBounds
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
        if let outCard, outCard.previewView.isDragging || outCard.isShowingMenu { return }

        let front = focus == nil ? spread.front : spread.front.insetBy(dx: 0, dy: ThumbnailSpread.slack)
        if front.contains(pointer) {
            setFocus(nil)
        } else if let next = spread.focus(at: pointer, from: previous, current: focus) {
            updateButtons(from: previous, to: pointer, isNewCard: next.index != focus?.index)
            setFocus(next)
        }
    }

    private func updateButtons(from previous: CGPoint, to pointer: CGPoint, isNewCard: Bool) {
        let isSideways = ThumbnailSpread.isSideways(from: previous, to: pointer)
        travelAcross = isSideways ? travelAcross + abs(pointer.x - previous.x) : 0
        if isSideways {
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
