import AppKit

struct ScrollOverviewPosition: Equatable {
    private static let timeConstant: TimeInterval = 0.06
    private static let closeEnough: CGFloat = 0.5

    var pictureHeight: CGFloat
    var visibleTop: CGFloat
    var visibleBottom: CGFloat

    mutating func move(toward target: Self, after seconds: TimeInterval) {
        let share = 1 - exp(-max(0, seconds) / Self.timeConstant)
        func step(_ value: CGFloat, _ target: CGFloat) -> CGFloat {
            abs(target - value) <= Self.closeEnough ? target : value + (target - value) * share
        }
        pictureHeight = min(step(pictureHeight, target.pictureHeight), target.pictureHeight)
        visibleTop = step(visibleTop, target.visibleTop)
        visibleBottom = step(visibleBottom, target.visibleBottom)
    }
}

enum ScrollOverviewLayout {
    static let minimumStripWidth: CGFloat = 24
    static let minimumFrameHeight: CGFloat = 6

    static func stripFrame(pictureSize: CGSize, in room: CGRect) -> CGRect {
        guard pictureSize.width > 0, pictureSize.height > 0 else { return .zero }
        let fullWidth = min(room.width, pictureSize.width)
        var size = CGSize(width: fullWidth, height: pictureSize.height * fullWidth / pictureSize.width)
        if size.height > room.height {
            let fittingWidth = pictureSize.width * room.height / pictureSize.height
            size = CGSize(width: max(fittingWidth, min(fullWidth, minimumStripWidth)), height: room.height)
        }
        return CGRect(x: room.midX - size.width / 2, y: room.minY, width: size.width, height: size.height)
    }

    static func visibleFrame(of position: ScrollOverviewPosition, in strip: CGRect) -> CGRect {
        guard position.pictureHeight > 0 else { return .zero }
        let scale = strip.height / position.pictureHeight
        let top = min(max(position.visibleTop, 0), position.pictureHeight) * scale
        let bottom = min(max(position.visibleBottom, 0), position.pictureHeight) * scale
        let height = min(max(bottom - top, minimumFrameHeight), strip.height)
        let y = min(max((top + bottom - height) / 2, 0), strip.height - height)
        return CGRect(x: strip.minX, y: strip.minY + y, width: strip.width, height: height)
    }
}

final class ScrollOverviewView: NSView {
    private static let padding: CGFloat = 10
    private static let titleHeight: CGFloat = 30

    var movesAtOnce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    private(set) var isLost = false
    private(set) var position: ScrollOverviewPosition?
    private(set) var stripFrame = CGRect.zero
    private(set) var visibleFrame = CGRect.zero

    private var target: ScrollOverviewPosition?
    private var imageHeight: CGFloat = 0
    private let pictureWidth: CGFloat
    private let canvas = Canvas()
    private let stripLayer = CALayer()
    private let imageLayer = CALayer()
    private let visibleLayer = CAShapeLayer()
    private let dashGapLayer = CAShapeLayer()
    private var displayLink: CADisplayLink?
    private var lastFrameTime: CFTimeInterval?

    static func stripRoom(in size: CGSize) -> CGRect {
        CGRect(
            x: padding,
            y: titleHeight,
            width: size.width - 2 * padding,
            height: size.height - titleHeight - padding
        )
    }

    init(frame: CGRect, pictureWidth: CGFloat) {
        self.pictureWidth = pictureWidth
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.35)
            shadow.shadowBlurRadius = 10
            shadow.shadowOffset = CGSize(width: 0, height: -4)
            return shadow
        }()

        let background = NSVisualEffectView.controlPanelBackground()
        let title = NSTextField(labelWithString: String(localized: "Overview"))
        title.font = .systemFont(ofSize: 11, weight: .medium)
        title.textColor = .secondaryLabelColor
        title.alignment = .center
        title.lineBreakMode = .byTruncatingTail
        title.cell?.setAccessibilityElement(false)
        canvas.wantsLayer = true
        for view in [background, canvas, title] {
            view.frame = bounds
            addSubview(view)
        }
        let titleSize = title.fittingSize
        title.frame = CGRect(
            x: 1,
            y: bounds.maxY - (Self.titleHeight + titleSize.height) / 2,
            width: bounds.width - 2,
            height: titleSize.height
        ).integral
        addStrip()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ScrollOverviewView is created in code only")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func isAccessibilityHidden() -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stop()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for layer in [stripLayer, imageLayer, visibleLayer, dashGapLayer] {
            layer.contentsScale = scale
        }
    }

    func show(_ overview: ScrollOverview, scale: CGFloat) {
        let target = ScrollOverviewPosition(
            pictureHeight: CGFloat(overview.pictureHeight) / scale,
            visibleTop: CGFloat(overview.visibleRows.lowerBound) / scale,
            visibleBottom: CGFloat(overview.visibleRows.upperBound) / scale
        )
        self.target = target
        imageHeight = CGFloat(overview.imageHeight) / scale
        withoutAnimation { imageLayer.contents = overview.image }
        if movesAtOnce || position == nil {
            position = target
        } else {
            position?.move(toward: target, after: 0)
        }
        layOutStrip()
        if position != target {
            startMoving()
        }
    }

    func setLost(_ isLost: Bool) {
        self.isLost = isLost
        withoutAnimation(showVisibleFrame)
    }

    func advance(by seconds: TimeInterval) {
        guard let target, position != target else { return stop() }
        position?.move(toward: target, after: seconds)
        layOutStrip()
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func startMoving() {
        guard displayLink == nil, window != nil else { return }
        lastFrameTime = nil
        let link = displayLink(target: self, selector: #selector(displayLinkFired))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func displayLinkFired(_ link: CADisplayLink) {
        let time = link.targetTimestamp - (lastFrameTime ?? link.timestamp)
        lastFrameTime = link.targetTimestamp
        advance(by: time)
    }

    private func addStrip() {
        stripLayer.masksToBounds = true
        stripLayer.cornerRadius = 2
        imageLayer.minificationFilter = .trilinear
        imageLayer.contentsGravity = .resize
        for layer in [visibleLayer, dashGapLayer] {
            layer.fillColor = nil
            layer.lineWidth = 2
        }
        dashGapLayer.strokeColor = NSColor.black.withAlphaComponent(0.7).cgColor
        dashGapLayer.isHidden = true
        visibleLayer.shadowColor = .black
        visibleLayer.shadowOpacity = 0.5
        visibleLayer.shadowRadius = 1.5
        visibleLayer.shadowOffset = .zero
        stripLayer.addSublayer(imageLayer)
        canvas.layer?.addSublayer(stripLayer)
        canvas.layer?.addSublayer(dashGapLayer)
        canvas.layer?.addSublayer(visibleLayer)
    }

    private func layOutStrip() {
        guard let position else { return }
        stripFrame = ScrollOverviewLayout.stripFrame(
            pictureSize: CGSize(width: pictureWidth, height: position.pictureHeight),
            in: Self.stripRoom(in: bounds.size)
        )
        visibleFrame = ScrollOverviewLayout.visibleFrame(of: position, in: stripFrame)
        withoutAnimation {
            stripLayer.frame = stripFrame
            imageLayer.frame = CGRect(
                x: 0,
                y: 0,
                width: stripFrame.width,
                height: imageHeight * stripFrame.height / position.pictureHeight
            )
            showVisibleFrame()
        }
    }

    private func showVisibleFrame() {
        let path = CGPath(
            roundedRect: visibleFrame.insetBy(dx: -2, dy: -1),
            cornerWidth: 2,
            cornerHeight: 2,
            transform: nil
        )
        visibleLayer.path = path
        dashGapLayer.path = path
        dashGapLayer.isHidden = !isLost
        visibleLayer.strokeColor = (isLost ? LostNoticeView.yellow : .controlAccentColor).cgColor
        visibleLayer.lineDashPattern = isLost ? [5, 3] : nil
    }

    private func withoutAnimation(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }

    private final class Canvas: NSView {
        override var isFlipped: Bool { true }
    }
}
