import AppKit

/// Decides when to tell the user that the content was lost: not for a moment
/// that passes by itself, and never for so short a time that it only flashes.
struct LostNoticeTiming {
    static let delay: Duration = .milliseconds(200)
    static let minimumDuration: Duration = .milliseconds(500)

    private(set) var isShown = false
    private(set) var nextChange: ContinuousClock.Instant?
    private var shownAt: ContinuousClock.Instant?

    mutating func update(isLost: Bool, at now: ContinuousClock.Instant) {
        guard isLost != isShown else {
            nextChange = nil
            return
        }
        if nextChange == nil {
            nextChange = isLost ? now + Self.delay : (shownAt ?? now) + Self.minimumDuration
        }
        advance(to: now)
    }

    mutating func advance(to now: ContinuousClock.Instant) {
        guard let nextChange, now >= nextChange else { return }
        isShown.toggle()
        shownAt = isShown ? now : nil
        self.nextChange = nil
    }
}

final class LostNotice {
    private let view: LostNoticeView
    private let announce: @MainActor (String) -> Void
    var onChange: ((Bool) -> Void)?
    private var timing = LostNoticeTiming()
    private var timer: Task<Void, Never>?

    init(
        view: LostNoticeView,
        announce: @escaping @MainActor (String) -> Void = LostNotice.announceToVoiceOver
    ) {
        self.view = view
        self.announce = announce
    }

    func update(isLost: Bool) {
        timing.update(isLost: isLost, at: .now)
        apply()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func apply() {
        stop()
        if timing.isShown != view.isShown {
            if timing.isShown {
                view.show()
                announce(String(localized: "Scroll back a little, then more slowly"))
            } else {
                view.hide()
                announce(String(localized: "Scroll to capture more"))
            }
            onChange?(view.isShown)
        }
        guard let nextChange = timing.nextChange else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(until: nextChange, clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            timing.advance(to: .now)
            apply()
        }
    }

    private static func announceToVoiceOver(_ text: String) {
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }
}

/// Lies over the RecordedAreaOverlayView, which recordings use as well, and
/// covers its border.
final class LostNoticeView: NSView {
    static let borderWidth: CGFloat = 4
    static let yellow = NSColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 1)
    private static let fadeDuration: TimeInterval = 0.15

    private(set) var isShown = false
    var labelFrame: CGRect { label.frame }

    /// The user can move the bar at any time. The label keeps clear of it.
    weak var bar: NSWindow? {
        didSet {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(barDidMove(_:)),
                name: NSWindow.didMoveNotification,
                object: bar
            )
        }
    }

    var overviewFrame: CGRect?

    private let area: CGRect
    private let topInset: CGFloat
    private let border = NSView()
    private let label = LostNoticeLabel()

    /// - Parameter topInset: The height of the camera housing, which would hide the label.
    init(frame: CGRect, area: CGRect, topInset: CGFloat) {
        self.area = area
        self.topInset = topInset
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        alphaValue = 0

        border.frame = Self.borderFrame(around: area, in: bounds)
        border.wantsLayer = true
        border.layer?.borderWidth = Self.borderWidth
        border.layer?.borderColor = Self.yellow.cgColor
        addSubview(border)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("LostNoticeView is created in code only")
    }

    override var isFlipped: Bool { true }

    func show() {
        isShown = true
        placeLabel()
        isHidden = false
        fade(to: 1)
    }

    @objc private func barDidMove(_ notification: Notification) {
        placeLabel()
    }

    private func placeLabel() {
        let barFrame = bar.flatMap { bar in
            window.map { convert($0.convertFromScreen(bar.frame), from: nil) }
        }
        var room = bounds
        room.origin.y += topInset
        room.size.height -= topInset
        label.frame = Self.labelFrame(
            ofSize: label.fittingSize,
            for: area,
            in: room,
            avoiding: barFrame,
            beside: overviewFrame
        )
    }

    func hide() {
        isShown = false
        fade(to: 0)
    }

    private func fade(to alpha: CGFloat) {
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Self.fadeDuration
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            animator().alphaValue = alpha
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShown else { return }
                self.isHidden = true
            }
        }
    }

    /// Around the area, or inside it where the area ends at the edge of the screen.
    static func borderFrame(around area: CGRect, in bounds: CGRect) -> CGRect {
        area.insetBy(dx: -borderWidth, dy: -borderWidth).intersection(bounds)
    }

    /// Inside the area at the top, unless the label would cover much of a small
    /// area. Then it goes over or under the area. It is never behind the bar.
    /// Coordinates run downwards.
    static func labelFrame(
        ofSize size: CGSize,
        for area: CGRect,
        in room: CGRect,
        avoiding bar: CGRect?,
        beside overview: CGRect? = nil
    ) -> CGRect {
        let gap: CGFloat = 12
        let limits = room.insetBy(dx: gap, dy: gap)
        let middle = min(max(area.midX - size.width / 2, limits.minX), limits.maxX - size.width)
        func frame(x: CGFloat = middle, y: CGFloat) -> CGRect {
            CGRect(origin: CGPoint(x: x.rounded(.down), y: y.rounded()), size: size)
        }

        let top = max(area.minY, room.minY)
        let inside = frame(y: top + gap)
        var candidates = [
            frame(y: area.minY - gap - size.height),
            frame(y: area.maxY + gap),
            inside,
        ]
        if area.width >= size.width + 2 * gap, area.maxY - top >= 4 * size.height {
            candidates.insert(inside, at: 0)
        }
        if let bar {
            candidates += [frame(y: bar.maxY + gap), frame(y: bar.minY - gap - size.height)]
        }
        if let overview {
            let (left, right) = (overview.minX - gap - size.width, overview.maxX + gap)
            candidates = candidates.flatMap { [$0, frame(x: left, y: $0.minY), frame(x: right, y: $0.minY)] }
        }
        return candidates.first { candidate in
            limits.contains(candidate) && ![bar, overview].contains { $0?.intersects(candidate) == true }
        } ?? inside
    }
}

private final class LostNoticeLabel: NSView {
    private static let ink = NSColor(srgbRed: 0.15, green: 0.11, blue: 0, alpha: 1)
    private static let height: CGFloat = 30

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = LostNoticeView.yellow.cgColor
        layer?.cornerRadius = Self.height / 2
        shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.35)
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = CGSize(width: 0, height: -2)
            return shadow
        }()

        let text = NSTextField(labelWithString: String(localized: "Scroll back a little"))
        text.font = .systemFont(ofSize: 13, weight: .semibold)
        text.textColor = Self.ink
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        icon.contentTintColor = Self.ink

        let stack = NSStackView(views: [icon, text])
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.heightAnchor.constraint(equalToConstant: Self.height),
        ])
        frame.size = fittingSize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("LostNoticeLabel is created in code only")
    }
}
