import AppKit

/// The card beside the System Settings window, on the same paper as the
/// thumbnails. Clicking or dragging on it leaves System Settings active.
final class PermissionGuidePanel: NSPanel {
    var onClose: (() -> Void)?
    var onDragStart: (() -> Void)?

    private let guideView: PermissionGuideView

    var isDragging: Bool { guideView.icon.isDragging }

    init(style: PermissionGuideStyle) {
        guideView = PermissionGuideView(style: style)
        super.init(
            contentRect: CGRect(origin: .zero, size: guideView.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        contentView = guideView
        // The level keeps it out of screenshots, as it does the thumbnails.
        level = ThumbnailPanel.windowLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none

        guideView.closeButton.handler = { [weak self] in self?.onClose?() }
        guideView.icon.onDragStart = { [weak self] in self?.onDragStart?() }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The card never takes the focus, so VoiceOver would not notice it.
    func announce() {
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: guideView.texts.joined(separator: "\n"),
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }
}

final class PermissionGuideView: NSView {
    let icon: AppIconDragView
    let closeButton = PanelButton(title: "")

    private static let margin: CGFloat = 9
    private let paper = NSView()
    private let title = NSTextField(labelWithString: String(localized: "Turn on Pashari for screen recording"))
    private let hint: NSTextField
    /// For a permission that reaches Pashari only once it starts again, and
    /// for an entry left over from an older version, which looks turned on.
    private let recovery = NSTextField(labelWithString: String(
        localized: "On, but captures still fail? Reopen Pashari, or remove it with − and capture again."
    ))

    var texts: [String] { [title, hint, recovery].map(\.stringValue) }

    init(style: PermissionGuideStyle) {
        icon = AppIconDragView(isDraggable: style == .dragIcon)
        hint = NSTextField(labelWithString: style.hint)
        super.init(frame: .zero)

        paper.wantsLayer = true
        paper.layer?.cornerRadius = 16
        paper.layer?.cornerCurve = .continuous
        paper.layer?.borderWidth = 1
        title.font = .systemFont(ofSize: 15, weight: .bold)
        hint.font = .systemFont(ofSize: 12.5)
        hint.textColor = .secondaryLabelColor
        recovery.font = .systemFont(ofSize: 11)
        recovery.textColor = .secondaryLabelColor

        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        closeButton.image = NSImage(
            systemSymbolName: "xmark.circle.fill",
            accessibilityDescription: String(localized: "Close")
        )?.withSymbolConfiguration(
            .init(pointSize: 18, weight: .regular).applying(.init(paletteColors: [.white, .systemGray]))
        )

        let text = NSStackView(views: [title, hint, recovery])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 5
        let content = NSStackView(views: [icon, text, SwitchPicture()])
        content.spacing = 14
        content.setCustomSpacing(22, after: text)
        content.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 20)

        for view in [paper, content, closeButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            // The close button hangs over the corner of the paper.
            paper.topAnchor.constraint(equalTo: topAnchor, constant: Self.margin),
            paper.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.margin),
            paper.leadingAnchor.constraint(equalTo: leadingAnchor),
            paper.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.topAnchor.constraint(equalTo: paper.topAnchor, constant: 9),
            content.bottomAnchor.constraint(equalTo: paper.bottomAnchor, constant: -9),
            content.heightAnchor.constraint(equalToConstant: 70),
            content.leadingAnchor.constraint(equalTo: paper.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: paper.trailingAnchor),
            closeButton.centerXAnchor.constraint(equalTo: paper.trailingAnchor, constant: -3),
            closeButton.centerYAnchor.constraint(equalTo: paper.topAnchor, constant: 3),
        ])
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PermissionGuideView is created in code only")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let colors = ThumbnailStyle.colors(for: effectiveAppearance)
        paper.layer?.backgroundColor = colors.paper
        paper.layer?.borderColor = colors.edge
        title.textColor = colors.ink
    }
}

/// The app's icon, which can be dragged like the app's file in Finder.
final class AppIconDragView: NSView, NSDraggingSource {
    var onDragStart: (() -> Void)?
    private(set) var isDragging = false

    private static let iconSize: CGFloat = 60
    private let isDraggable: Bool
    private var mouseDownEvent: NSEvent?

    init(isDraggable: Bool) {
        self.isDraggable = isDraggable
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Pashari")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AppIconDragView is created in code only")
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 70, height: 70) }

    private var iconFrame: CGRect {
        CGRect(
            x: bounds.midX - Self.iconSize / 2,
            y: bounds.midY - Self.iconSize / 2,
            width: Self.iconSize,
            height: Self.iconSize
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage.draw(in: iconFrame)
        guard isDraggable else { return }
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 17, yRadius: 17)
        outline.lineWidth = 1.6
        outline.setLineDash([5, 4], count: 2, phase: 0)
        NSColor(cgColor: ThumbnailStyle.badge)?.withAlphaComponent(0.75).setStroke()
        outline.stroke()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = isDraggable ? event : nil
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard
            let mouseDownEvent,
            ThumbnailPreviewView.distance(mouseDownEvent.locationInWindow, event.locationInWindow) >= 4
        else {
            return
        }
        self.mouseDownEvent = nil
        isDragging = true
        onDragStart?()

        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(iconFrame, contents: NSApp.applicationIconImage)
        beginDraggingSession(with: [item], event: mouseDownEvent, source: self)
        Log.guide.info("Dragging \(Bundle.main.bundlePath, privacy: .public)")
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        isDragging = false
        Log.guide.info("Drag ended, accepted: \(!operation.isEmpty, privacy: .public)")
    }
}

/// A picture of a switch that is on, as the one in the list should be. A real
/// switch would invite a click.
private final class SwitchPicture: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 36, height: 20) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        NSColor.white.setFill()
        let knob = CGRect(x: bounds.maxX - 22, y: 2, width: 20, height: bounds.height - 4)
        NSBezierPath(roundedRect: knob, xRadius: knob.height / 2, yRadius: knob.height / 2).fill()
    }
}
