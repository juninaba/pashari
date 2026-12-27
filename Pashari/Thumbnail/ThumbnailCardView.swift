import AppKit
import QuartzCore

/// One capture's thumbnail: a little instant photo with its buttons on the
/// wide bottom edge of the paper.
///
/// What it shows is drawn by layers of its own, `paper` and the ones on
/// it, so that a pile can turn and move the photo freely. (AppKit puts a
/// view's own layer straight again whenever the view moves.) The views on
/// top are see-through and always upright: they only take clicks and
/// drags, and tell VoiceOver what is there.
final class ThumbnailCardView: NSView, NSMenuDelegate {
    var onCopy: (() -> Void)?
    var onCopyText: (() -> Void)?
    var onSave: (() -> Void)?
    var onAnnotate: (() -> Void)?
    var onRemoveBackground: (() -> Void)?
    var onPin: (() -> Void)?
    /// A recording's card has Play where a screenshot's has Annotate.
    var onPlay: (() -> Void)?
    var onClose: (() -> Void)?
    var onMenuEnd: (() -> Void)?

    /// How long the recording is, for a recording's card.
    let duration: TimeInterval?
    let recordingFormat: RecordingFormat?
    private let isCutout: Bool
    private let canPlay: Bool
    private let previewFrame: CGRect

    let previewView: ThumbnailPreviewView
    private let toolbar: NSView
    private var actionButtons: [ThumbnailButton] = []
    private var actionsEnabled = true
    private var feedbackView: CaptureFeedbackView?
    var showsFeedback: Bool { feedbackView != nil }
    private(set) var isShowingMenu = false
    private weak var activeMenu: NSMenu?
    private(set) var isConvertingGIF = false

    /// The photo as it shows on screen.
    let paper = CALayer()
    private let picture = CALayer()
    private var durationTag: CALayer?
    private var durationTagLabel: CATextLayer?
    private var durationTagPlayMark: CAShapeLayer?
    private let badge = CALayer()
    private let badgeLabel = CATextLayer()
    private(set) var badgeCount: Int?

    /// Set while the card fades away; it takes no more clicks by then.
    private(set) var isLeaving = false
    /// Where the photo showed, in the superview, when it began to fade away.
    private(set) var leavingFrame: CGRect?
    /// Where the photo is gliding to, and how fast it does now.
    private var target: Pose?
    private var velocity = Pose.zero
    private var hasGrip = false
    /// What slows the spring down: a new card may bounce more.
    private var damping = ThumbnailCardView.calmDamping
    private static let calmDamping: Double = 28
    private static let stiffness: Double = 330

    /// Whether the card shows its buttons: the newest one does, and the one
    /// at the pointer while they may be needed. Otherwise a click there is
    /// one on the photo.
    var showsButtons = true {
        didSet {
            guard showsButtons != oldValue else { return }
            // Hidden, they are out of reach for clicks and VoiceOver.
            toolbar.isHidden = !showsButtons || showsFeedback
            actionButtons.forEach { $0.isShown = showsButtons }
            updatePreviewToolTip()
        }
    }

    /// The buttons of a quiet card are faint until the pointer is on it, so
    /// that the photo is what one sees.
    var isQuiet = false {
        didSet {
            guard isQuiet != oldValue else { return }
            refreshHover()
        }
    }
    private var isPointerInside = false

    /// Dragging and menus can skip the pointer's exit.
    func refreshHover() {
        if let window {
            let pointer = window.convertPoint(fromScreen: NSEvent.mouseLocation)
            isPointerInside = bounds.contains(convert(pointer, from: nil))
        }
        updateQuiet()
        actionButtons.forEach { $0.refreshHover() }
    }

    private func updateQuiet() {
        let isFaint = isQuiet && !isPointerInside
            && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        actionButtons.forEach { $0.isFaint = isFaint }
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        updateQuiet()
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        updateQuiet()
    }

    /// `duration` is given for a recording, and nil for a screenshot.
    init(
        imageSize: CGSize,
        isCutout: Bool = false,
        duration: TimeInterval? = nil,
        recordingFormat: RecordingFormat? = nil,
        canPlay: Bool = true
    ) {
        let size = ThumbnailLayout.cardSize(for: imageSize)
        let previewFrame = ThumbnailLayout.previewFrame(inCardOf: size)
        self.previewFrame = previewFrame
        self.isCutout = isCutout
        previewView = ThumbnailPreviewView(frame: previewFrame)
        toolbar = NSView(frame: CGRect(x: 0, y: 0, width: size.width, height: ThumbnailLayout.toolbarHeight))
        self.duration = duration
        let effectiveFormat = duration == nil ? nil : (recordingFormat ?? .mp4)
        self.recordingFormat = effectiveFormat
        self.canPlay = duration != nil && canPlay
        super.init(frame: CGRect(origin: .zero, size: size))

        wantsLayer = true
        layer?.addSublayer(paper)
        CALayer.withoutAnimation {
            setUpPaper(previewFrame: previewFrame)
            if let duration, let effectiveFormat {
                setUpDurationTag(duration, format: effectiveFormat)
            }
            setUpBadge()
        }
        updateColors()
        addSubview(previewView)
        addSubview(toolbar)
        makeButtons()
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ThumbnailCardView is created in code only")
    }

    /// The picture "develops" on the paper when it is ready, like an
    /// instant photo does.
    func show(_ image: CGImage) {
        previewView.show(image)
        CATransaction.begin()
        CATransaction.setAnimationDuration(ThumbnailMotion.isReduced ? 0 : 0.35)
        picture.contents = image
        CATransaction.commit()
    }

    var hasPicture: Bool { picture.contents != nil }

    func setActionsEnabled(_ enabled: Bool) {
        actionsEnabled = enabled
        actionButtons.forEach { $0.isEnabled = enabled }
        activeMenu?.items.forEach {
            if !$0.isSeparatorItem { $0.isEnabled = enabled }
        }
    }

    func setConvertingGIF(_ converting: Bool) {
        guard isConvertingGIF != converting else { return }
        isConvertingGIF = converting
        updatePreviewToolTip()
        guard let duration, let recordingFormat else { return }
        CALayer.withoutAnimation {
            updateDurationTag(duration, format: recordingFormat)
        }
    }

    private func updatePreviewToolTip() {
        previewView.toolTip = isConvertingGIF && showsButtons ? String(localized: "Converting to GIF…") : nil
    }

    func showFeedback(_ feedback: CaptureFeedbackView) {
        activeMenu?.cancelTracking()
        setBadgeCount(nil, animated: false)
        previewView.isHidden = true
        toolbar.isHidden = true
        CALayer.withoutAnimation { actionButtons.forEach { $0.look.isHidden = true } }
        feedback.cover(bounds.insetBy(dx: 3, dy: 3))
        addSubview(feedback)
        feedbackView = feedback
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil {
            cancelActiveMenu()
        }
        super.viewWillMove(toSuperview: newSuperview)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isLeaving, !showsFeedback, let hit = super.hitTest(point) else { return nil }
        // The photo can be taken by its paper too.
        return hit === self ? previewView : hit
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard duration == nil, !isLeaving, !showsFeedback else { return nil }
        return makeContextMenu()
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let menu = menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        super.mouseDown(with: event)
    }

    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        menu.addItem(makeMenuItem(String(localized: "Copy"), #selector(performCopy)))
        menu.addItem(makeMenuItem(String(localized: "Copy Text"), #selector(performCopyText)))
        menu.addItem(makeMenuItem(String(localized: "Save"), #selector(performSave)))
        menu.addItem(makeMenuItem(String(localized: "Annotate"), #selector(performAnnotate)))
        if !isCutout {
            menu.addItem(makeMenuItem(String(localized: "Remove Background"), #selector(performRemoveBackground)))
        }
        menu.addItem(makeMenuItem(String(localized: "Pin to Screen"), #selector(performPin)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(String(localized: "Close"), #selector(performClose)))
        return menu
    }

    private func makeMenuItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = actionsEnabled
        return item
    }

    func cancelActiveMenu() {
        activeMenu?.cancelTrackingWithoutAnimation()
    }

    func menuWillOpen(_ menu: NSMenu) {
        activeMenu = menu
        isShowingMenu = true
    }

    func menuDidClose(_ menu: NSMenu) {
        if activeMenu === menu {
            activeMenu = nil
        }
        isShowingMenu = false
        refreshHover()
        onMenuEnd?()
    }

    @objc private func performCopy() {
        guard actionsEnabled, !isLeaving, !showsFeedback else { return }
        onCopy?()
    }

    @objc private func performCopyText() {
        guard actionsEnabled, !isLeaving, !showsFeedback else { return }
        onCopyText?()
    }

    @objc private func performSave() {
        guard actionsEnabled, !isLeaving, !showsFeedback else { return }
        onSave?()
    }

    @objc private func performAnnotate() {
        guard actionsEnabled, !isLeaving, !showsFeedback else { return }
        onAnnotate?()
    }

    private func performPlay() {
        guard actionsEnabled, !isLeaving, !showsFeedback, canPlay else { return }
        onPlay?()
    }

    /// Does what the card's Annotate or Play button does.
    func open() {
        if duration == nil {
            performAnnotate()
        } else {
            performPlay()
        }
    }

    @objc private func performRemoveBackground() {
        guard actionsEnabled, !isLeaving, !showsFeedback else { return }
        onRemoveBackground?()
    }

    @objc private func performPin() {
        guard actionsEnabled, !isLeaving, !showsFeedback else { return }
        onPin?()
    }

    @objc private func performClose() {
        guard actionsEnabled, !isLeaving, !showsFeedback else { return }
        onClose?()
    }

    /// Where the photo shows now, in the superview. While it glides to a
    /// new place, that is not where the card is laid out.
    var shownFrame: CGRect {
        paper.frame.offsetBy(dx: frame.minX, dy: frame.minY)
    }

    /// Where `point` (in the superview), on the card as it shows on screen
    /// now, lies on the card as it is laid out; nil where the card does not
    /// show. The two differ while the photo glides to a new place.
    func laidOutPoint(forShownPoint point: CGPoint) -> CGPoint? {
        guard !isLeaving else { return nil }
        let shown = paper.transform
        guard CATransform3DIsAffine(shown) else { return nil }
        // The paper turns and moves around its centre, the card's centre.
        let fromCenter = CGPoint(x: point.x - frame.midX, y: point.y - frame.midY)
            .applying(CATransform3DGetAffineTransform(shown).inverted())
        let onCard = CGPoint(x: bounds.midX + fromCenter.x, y: bounds.midY + fromCenter.y)
        guard bounds.contains(onCard) else { return nil }
        return CGPoint(x: frame.minX + onCard.x, y: frame.minY + onCard.y)
    }

    // MARK: - The look

    private func setUpPaper(previewFrame: CGRect) {
        paper.frame = bounds
        paper.cornerRadius = ThumbnailStyle.cornerRadius
        paper.cornerCurve = .continuous
        paper.borderWidth = 0.5
        paper.shadowColor = CGColor(gray: 0, alpha: 1)
        paper.shadowOpacity = 0.32
        paper.shadowRadius = 9
        paper.shadowOffset = CGSize(width: 0, height: -4)
        // Given the shape, Core Animation does not have to work it out
        // from the pixels, which would take an extra pass for every frame.
        paper.shadowPath = CGPath(
            roundedRect: bounds,
            cornerWidth: ThumbnailStyle.cornerRadius,
            cornerHeight: ThumbnailStyle.cornerRadius,
            transform: nil
        )

        picture.frame = previewFrame
        picture.cornerRadius = ThumbnailStyle.pictureCornerRadius
        picture.cornerCurve = .continuous
        picture.masksToBounds = true
        picture.contentsGravity = .resizeAspect
        // Small in the column, the picture would shimmer as it moves.
        picture.minificationFilter = .trilinear
        picture.borderWidth = 0.5
        paper.addSublayer(picture)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    /// Paints the photo for the card's appearance, light or dark.
    private func updateColors() {
        let colors = ThumbnailStyle.colors(for: effectiveAppearance)
        CALayer.withoutAnimation {
            paper.backgroundColor = colors.paper
            paper.borderColor = colors.edge
            picture.backgroundColor = colors.pictureBackground
            picture.borderColor = colors.pictureEdge
            // A ring of paper sets the badge off from the photo under it.
            badge.borderColor = colors.paper
        }
    }

    /// A play mark (or "GIF") and the recording's length, in the bottom-right
    /// corner of the picture, as videos have in Photos.
    private func setUpDurationTag(_ duration: TimeInterval, format: RecordingFormat) {
        let tag = CALayer()
        tag.backgroundColor = CGColor(gray: 0, alpha: 0.6)
        tag.cornerRadius = 5
        tag.cornerCurve = .continuous

        let mark = CGSize(width: 7, height: 8)
        let triangle = CGMutablePath()
        triangle.move(to: CGPoint(x: 0, y: 0))
        triangle.addLine(to: CGPoint(x: mark.width, y: mark.height / 2))
        triangle.addLine(to: CGPoint(x: 0, y: mark.height))
        triangle.closeSubpath()
        let playMark = CAShapeLayer()
        playMark.path = triangle
        playMark.fillColor = CGColor(gray: 1, alpha: 1)
        playMark.frame = CGRect(x: 6, y: (18 - mark.height) / 2, width: mark.width, height: mark.height)
        tag.addSublayer(playMark)

        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let label = CATextLayer()
        label.font = font
        label.fontSize = font.pointSize
        label.foregroundColor = CGColor(gray: 1, alpha: 1)
        // Text is drawn as pixels; two per point keeps it sharp on Retina
        // displays and is merely sampled down on others.
        label.contentsScale = 2
        label.truncationMode = .end
        tag.addSublayer(label)
        paper.addSublayer(tag)

        durationTag = tag
        durationTagLabel = label
        durationTagPlayMark = playMark
        updateDurationTag(duration, format: format)
    }

    private func updateDurationTag(_ duration: TimeInterval, format: RecordingFormat) {
        guard let tag = durationTag, let label = durationTagLabel, let playMark = durationTagPlayMark else { return }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let text = isConvertingGIF
            ? String(localized: "Converting to GIF…")
            : Self.durationTagText(duration, format: format)
        let showsPlayMark = !isConvertingGIF && format == .mp4
        let height: CGFloat = 18
        let markWidth: CGFloat = 7
        let textOriginX: CGFloat = showsPlayMark ? 6 + markWidth + 4 : 6
        let maxTagWidth = max(40, previewFrame.width - 10)
        let maxTextWidth = max(12, maxTagWidth - textOriginX - 6)
        let textWidth = min(ceil((text as NSString).size(withAttributes: [.font: font]).width), maxTextWidth)
        let width = textOriginX + textWidth + 6
        let lineHeight = ceil(font.ascender - font.descender)

        playMark.isHidden = !showsPlayMark
        label.string = text
        label.frame = CGRect(x: textOriginX, y: (height - lineHeight) / 2, width: textWidth, height: lineHeight)
        tag.frame = CGRect(x: previewFrame.maxX - 5 - width, y: previewFrame.minY + 5, width: width, height: height)
    }

    var durationTagDisplayText: String? {
        durationTagLabel?.string as? String
    }

    /// "0:12": whole seconds, and at least one for a recording that lasted
    /// less.
    static func durationText(_ duration: TimeInterval) -> String {
        RecordingControlPanel.time(max(1, duration.rounded()))
    }

    static func durationTagText(_ duration: TimeInterval, format: RecordingFormat) -> String {
        let time = durationText(duration)
        return switch format {
        case .mp4: time
        case .gif: "GIF \(time)"
        }
    }

    private func setUpBadge() {
        badge.backgroundColor = ThumbnailStyle.badge
        badge.borderWidth = 2
        badge.shadowColor = CGColor(gray: 0, alpha: 1)
        badge.shadowOpacity = 0.25
        badge.shadowRadius = 3
        badge.shadowOffset = CGSize(width: 0, height: -1)
        badge.opacity = 0

        let font = NSFont.systemFont(ofSize: 12, weight: .bold)
        badgeLabel.font = font
        badgeLabel.fontSize = font.pointSize
        badgeLabel.foregroundColor = CGColor(gray: 1, alpha: 1)
        badgeLabel.alignmentMode = .center
        badgeLabel.contentsScale = 2
        badge.addSublayer(badgeLabel)
        paper.addSublayer(badge)
    }

    /// Shows how many captures there are, in the top right corner, or hides
    /// the badge for nil.
    func setBadgeCount(_ count: Int?, animated: Bool) {
        guard count != badgeCount else { return }
        let wasShown = badgeCount != nil
        badgeCount = count
        if let count {
            let font = NSFont.systemFont(ofSize: 12, weight: .bold)
            let text = count > 99 ? "99+" : "\(count)"
            let textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
            let height: CGFloat = 22
            let width = max(height, textWidth + 12)
            let lineHeight = ceil(font.ascender - font.descender)
            CALayer.withoutAnimation {
                badge.bounds = CGRect(x: 0, y: 0, width: width, height: height)
                badge.cornerRadius = height / 2
                badge.shadowPath = CGPath(
                    roundedRect: badge.bounds,
                    cornerWidth: height / 2,
                    cornerHeight: height / 2,
                    transform: nil
                )
                badge.position = CGPoint(x: bounds.maxX - 4, y: bounds.maxY - 4)
                badgeLabel.string = text
                badgeLabel.frame = CGRect(x: 0, y: (height - lineHeight) / 2, width: width, height: lineHeight)
            }
        }
        let shown = count != nil
        guard shown != wasShown else { return }
        CALayer.withoutAnimation { badge.opacity = shown ? 1 : 0 }
        guard animated, !ThumbnailMotion.isReduced else { return }
        if shown {
            badge.add(ThumbnailMotion.fade(from: 0, to: 1, duration: 0.15), forKey: "fade")
            badge.add(
                ThumbnailMotion.spring(
                    keyPath: "transform.scale",
                    from: 0.4,
                    to: 1
                ),
                forKey: "pop"
            )
        } else {
            badge.add(ThumbnailMotion.fade(from: 1, to: 0, duration: 0.12), forKey: "fade")
        }
    }

    // MARK: - Moving

    /// Puts the card at `placement` (in its superview's coordinates).
    ///
    /// The see-through views jump straight there. With `animated`, the
    /// photo glides from wherever it shows now, keeping its speed if it is
    /// on its way already, so the two meet when it arrives (see `advance`).
    ///
    /// The card at the pointer has a `grip` on it: it gets there faster than
    /// the others make way. One that is there already is `clinging`: it
    /// moves along with its place at once, like something held in the hand,
    /// and only glides over what is left of an earlier move.
    ///
    /// Without `movingViews` the views stay behind: a small card in the
    /// column has no use for them, and moving those of every card with each
    /// move of the pointer would be work for nothing.
    func place(
        at placement: ThumbnailLayout.Placement,
        movingViews: Bool = true,
        grip: Bool = false,
        clinging: Bool = false,
        animated: Bool
    ) {
        var shown = shownPose
        if movingViews {
            setFrameOrigin(placement.frame.origin)
        }
        setHidden(placement.isHidden, animated: animated)
        let place = Pose(
            placement.frame.midX,
            placement.frame.midY,
            placement.angle,
            placement.scale
        )
        if place == target, animated {
            hasGrip = grip
            return
        }
        if clinging, let target {
            shown += place - target
        }
        hasGrip = grip
        target = place
        if animated, !ThumbnailMotion.isReduced {
            show(shown)
        } else {
            finishMoving()
        }
    }

    /// Where the photo's centre is in the superview (x and y), how far it is
    /// turned, and how much it is scaled.
    private typealias Pose = SIMD4<Double>

    private var shownPose: Pose {
        let shown = paper.transform
        return Pose(
            frame.midX + shown.m41,
            frame.midY + shown.m42,
            atan2(shown.m12, shown.m11),
            hypot(shown.m11, shown.m12)
        )
    }

    private func show(_ pose: Pose) {
        var transform = CATransform3DMakeTranslation(pose[0] - frame.midX, pose[1] - frame.midY, 0)
        transform = CATransform3DRotate(transform, pose[2], 0, 0, 1)
        transform = CATransform3DScale(transform, pose[3], pose[3], 1)
        CALayer.withoutAnimation { paper.transform = transform }
    }

    /// Lets the photo's spring pull it for `time` seconds. Returns whether
    /// it is still on its way.
    func advance(by time: TimeInterval) -> Bool {
        guard let target else { return false }
        // The spring is worked out in small steps, or it would overshoot
        // when a frame comes late.
        let stiffness = hasGrip ? Self.stiffness * 1.7 : Self.stiffness
        let damping = hasGrip ? self.damping * 1.3 : self.damping
        let steps = max(1, Int((time * 240).rounded(.up)))
        let step = time / Double(steps)
        var pose = shownPose
        for _ in 0..<steps {
            velocity += ((target - pose) * stiffness - velocity * damping) * step
            pose += velocity * step
        }
        // A twentieth of a point, or what that is at the edge of the card.
        let near = Pose(0.05, 0.05, 0.0004, 0.0004)
        let left = target - pose
        let hasArrived = (0..<4).allSatisfy {
            abs(left[$0]) < near[$0] && abs(velocity[$0]) < near[$0] * 20
        }
        if hasArrived {
            finishMoving()
        } else {
            show(pose)
        }
        return !hasArrived
    }

    /// Puts the photo where it is going at once.
    func finishMoving() {
        guard let target else { return }
        velocity = .zero
        damping = Self.calmDamping
        show(target)
    }

    private func setHidden(_ hidden: Bool, animated: Bool) {
        let opacity: Float = hidden ? 0 : 1
        guard paper.opacity != opacity else { return }
        let shown = paper.presentation()?.opacity ?? paper.opacity
        CALayer.withoutAnimation { paper.opacity = opacity }
        if animated {
            paper.add(ThumbnailMotion.fade(from: shown, to: opacity, duration: 0.15), forKey: "fade")
        }
    }

    /// For a new capture: the photo pops up from the corner of the screen
    /// with a little bounce.
    func popIn() {
        guard !ThumbnailMotion.isReduced else { return fadeIn() }
        var pose = shownPose
        pose -= Pose(28, 44, 9 * .pi / 180, 0.5)
        show(pose)
        damping = 16
        paper.add(ThumbnailMotion.fade(from: 0, to: 1, duration: 0.16), forKey: "fade")
    }

    func fadeIn() {
        guard paper.opacity > 0 else { return }
        paper.add(ThumbnailMotion.fade(from: 0, to: 1, duration: 0.2), forKey: "fade")
    }

    /// Fades the photo away, shrinking it a little, then calls `completion`.
    func fadeOut(completion: @escaping () -> Void) {
        activeMenu?.cancelTracking()
        isLeaving = true
        leavingFrame = shownFrame
        setBadgeCount(nil, animated: false)
        // Feedback sits above `paper` as its own view, so hiding it here
        // would uncover the thumbnail picture while the card fades out.
        // Fade the card's own layer instead so paper and feedback leave together.
        let target = showsFeedback ? (layer ?? paper) : paper
        guard !ThumbnailMotion.isReduced else {
            CALayer.withoutAnimation { target.opacity = 0 }
            completion()
            return
        }
        let shown = target.presentation()?.transform ?? target.transform
        let startOpacity = target.presentation()?.opacity ?? target.opacity
        let shrunk = Self.scaledAroundCenter(
            shown,
            in: target.bounds,
            anchorPoint: target.anchorPoint,
            scale: 0.85
        )
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        CALayer.withoutAnimation {
            target.opacity = 0
            target.transform = shrunk
        }
        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.fromValue = NSValue(caTransform3D: shown)
        shrink.toValue = NSValue(caTransform3D: shrunk)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = startOpacity
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [shrink, fade]
        group.duration = 0.18
        group.timingFunction = CAMediaTimingFunction(name: .easeIn)
        target.add(group, forKey: "leave")
        target.removeAnimation(forKey: "fade")
        CATransaction.commit()
    }

    private static func scaledAroundCenter(
        _ transform: CATransform3D,
        in bounds: CGRect,
        anchorPoint: CGPoint,
        scale: CGFloat
    ) -> CATransform3D {
        let dx = bounds.width * (0.5 - anchorPoint.x)
        let dy = bounds.height * (0.5 - anchorPoint.y)
        guard dx != 0 || dy != 0 else {
            return CATransform3DScale(transform, scale, scale, 1)
        }
        var result = CATransform3DTranslate(transform, dx, dy, 0)
        result = CATransform3DScale(result, scale, scale, 1)
        return CATransform3DTranslate(result, -dx, -dy, 0)
    }

    // MARK: - Buttons

    private func makeButtons() {
        var buttons = [
            ThumbnailButton(
                symbolName: "doc.on.doc",
                label: String(localized: "Copy"),
                action: { [weak self] in self?.onCopy?() }
            ),
            ThumbnailButton(
                symbolName: "square.and.arrow.down",
                label: String(localized: "Save"),
                action: { [weak self] in self?.onSave?() }
            ),
        ]
        if duration == nil {
            buttons.append(ThumbnailButton(
                symbolName: "pencil.and.outline",
                label: String(localized: "Annotate"),
                action: { [weak self] in self?.onAnnotate?() }
            ))
            buttons.append(ThumbnailButton(
                symbolName: "pin",
                label: String(localized: "Pin to Screen"),
                action: { [weak self] in self?.onPin?() }
            ))
        } else if canPlay {
            buttons.append(ThumbnailButton(
                symbolName: "play.fill",
                label: String(localized: "Play"),
                action: { [weak self] in self?.onPlay?() }
            ))
        }
        buttons.append(ThumbnailButton(
            symbolName: "xmark",
            label: String(localized: "Close"),
            isDiscarding: true,
            action: { [weak self] in self?.onClose?() }
        ))

        actionButtons = buttons
        // Pulled by a button, the photo comes along. Not by Close: sliding
        // off it is how one changes one's mind.
        for button in buttons.dropLast() {
            button.onPull = { [weak self] event in self?.previewView.beginDrag(with: event) ?? false }
        }
        let buttonWidth = bounds.width / CGFloat(buttons.count)
        for (index, button) in buttons.enumerated() {
            let frame = CGRect(
                x: CGFloat(index) * buttonWidth,
                y: 0,
                width: buttonWidth,
                height: ThumbnailLayout.toolbarHeight
            )
            button.frame = frame
            toolbar.addSubview(button)
            // The toolbar sits at the card's origin, so the button's frame
            // is also where its icon goes on the paper.
            CALayer.withoutAnimation { button.placeLook(in: frame) }
            paper.addSublayer(button.look)
        }
    }
}

/// A see-through button over one of the card's icons. The icon, and the
/// highlight under it while the pointer is over it, are layers on the
/// card's photo (`look`), so that they move and turn with it.
final class ThumbnailButton: NSButton {
    let look = CALayer()
    private let highlight = CALayer()
    private let icon = CALayer()
    private let symbolName: String
    private let label: String
    /// Whether it throws the capture away, which cannot be undone.
    private let isDiscarding: Bool
    private let handler: () -> Void
    private var appearedAt = CACurrentMediaTime()
    /// How long a button that discards has to show before it can be pressed:
    /// it may come up right under a pointer about to click the photo.
    static let discardingDelay: CFTimeInterval = 0.15
    /// How clear an icon is on a quiet card: clearly more than a disabled
    /// one, and at least 3:1 against the paper.
    static let faintOpacity: Float = 0.65
    /// Off for a small card in the column: its views are larger than the photo
    /// that shows, so they must not light up or explain themselves there.
    var isShown = true {
        didSet {
            toolTip = isShown ? label : nil
            if isShown {
                if !oldValue { appearedAt = CACurrentMediaTime() }
                isHovered = isPointerOver
            }
            // Quick to come, as the pointer waits for it.
            updateLook(animated: true, duration: isShown ? 0.08 : 0.12)
        }
    }
    var isFaint = false {
        didSet {
            guard isFaint != oldValue else { return }
            updateLook(animated: true)
        }
    }
    /// Called with the mouse-down when the mouse then moves away with the
    /// button pressed. Returns whether that began a drag.
    var onPull: ((NSEvent) -> Bool)?
    private var isHovered = false
    private var isPressed = false
    /// What the icon is drawn in now.
    private(set) var iconInk: NSColor?

    init(symbolName: String, label: String, isDiscarding: Bool = false, action handler: @escaping () -> Void) {
        self.symbolName = symbolName
        self.label = label
        self.isDiscarding = isDiscarding
        self.handler = handler
        super.init(frame: .zero)

        title = ""
        isBordered = false
        isTransparent = true
        toolTip = label
        setAccessibilityLabel(label)
        target = self
        action = #selector(performAction)

        CALayer.withoutAnimation {
            highlight.cornerRadius = 8
            highlight.cornerCurve = .continuous
            highlight.opacity = 0
            look.addSublayer(highlight)
            icon.contentsGravity = .resizeAspect
            look.addSublayer(icon)
        }
        updateLook(animated: false)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ThumbnailButton is created in code only")
    }

    func placeLook(in frame: CGRect) {
        look.frame = frame
        let center = CGPoint(x: frame.width / 2, y: frame.height / 2)
        highlight.bounds = CGRect(x: 0, y: 0, width: min(frame.width - 6, 34), height: 26)
        highlight.position = center
        icon.position = center
    }

    override var isEnabled: Bool {
        didSet { updateLook(animated: true) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        var ancestor = superview
        while let view = ancestor {
            if let menu = view.menu(for: event) { return menu }
            ancestor = view.superview
        }
        return nil
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateLook(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateLook(animated: true)
    }

    func refreshHover() {
        let hovered = isPointerOver
        guard hovered != isHovered else { return }
        isHovered = hovered
        updateLook(animated: false)
    }

    private var isPointerOver: Bool {
        guard let window else { return isHovered }
        let point = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        return bounds.contains(convert(point, from: nil))
    }

    /// Follows the mouse until it goes up, and acts if that is over the
    /// button as it shows on screen. NSButton's own tracking would test the
    /// button's frame, which jumps ahead while the photo glides to a new
    /// place, and ignore a click on the button the user sees.
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let menu = menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        // The second click of a double-click would land on the card that
        // takes this one's place once it goes: Close would then throw away
        // a capture nobody meant to.
        guard isEnabled, event.clickCount < 2, let window else { return }
        if isDiscarding, CACurrentMediaTime() - appearedAt < Self.discardingDelay {
            return
        }
        var isOver = true
        setPressed(true)
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            let location = Self.location(of: next, in: window)
            if next.type == .leftMouseDragged,
               ThumbnailPreviewView.distance(event.locationInWindow, location) >= 8,
               onPull?(event) == true {
                setPressed(false)
                return
            }
            isOver = showsButton(at: location)
            setPressed(isOver)
            if next.type == .leftMouseUp { break }
        }
        setPressed(false)
        if isOver {
            sendAction(action, to: target)
        }
    }

    /// Where `event` happened, in `window`. An event can come with another
    /// window, or none, and then gives its position in that window or on
    /// the screen.
    private static func location(of event: NSEvent, in window: NSWindow) -> NSPoint {
        if event.window === window {
            return event.locationInWindow
        }
        let onScreen = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
        return window.convertPoint(fromScreen: onScreen)
    }

    /// Whether the button shows at `location`, in the window, and is not
    /// covered by another card: the window's hit test knows where the cards
    /// show and which lies on top.
    private func showsButton(at location: NSPoint) -> Bool {
        guard let content = window?.contentView else { return false }
        let point = content.superview?.convert(location, from: nil) ?? location
        return content.hitTest(point) === self
    }

    private func setPressed(_ pressed: Bool) {
        guard pressed != isPressed else { return }
        isPressed = pressed
        updateLook(animated: !pressed)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLook(animated: false)
    }

    private var isLit: Bool { isShown && isEnabled && (isHovered || isPressed) }

    /// The ink of the icon and its highlight, for the card's appearance.
    private var ink: NSColor {
        let colors = ThumbnailStyle.colors(for: effectiveAppearance)
        return isDiscarding && isLit ? colors.warning : colors.ink
    }

    private func updateLook(animated: Bool, duration: CFTimeInterval = 0.12) {
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(duration)
        } else {
            CATransaction.setDisableActions(true)
        }
        let ink = ink
        if ink != iconInk, let image = Self.icon(named: symbolName, in: ink) {
            iconInk = ink
            icon.contents = image.image
            icon.bounds = CGRect(origin: .zero, size: image.size)
        }
        highlight.opacity = isLit ? 1 : 0
        highlight.backgroundColor = ink.withAlphaComponent(isPressed ? 0.2 : 0.1).cgColor
        icon.opacity = !isShown ? 0 : !isEnabled ? 0.35 : isFaint ? Self.faintOpacity : 1
        CATransaction.commit()
    }

    @objc private func performAction() {
        handler()
    }

    // MARK: - Icons

    private struct IconKey: Hashable {
        let symbolName: String
        let ink: NSColor
    }

    private static var icons: [IconKey: (image: CGImage, size: CGSize)] = [:]

    /// The symbol in `ink`, drawn at twice its size in points: sharp on
    /// Retina displays, and merely sampled down on others.
    private static func icon(named symbolName: String, in ink: NSColor) -> (image: CGImage, size: CGSize)? {
        let key = IconKey(symbolName: symbolName, ink: ink)
        if let icon = icons[key] { return icon }
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [ink]))
        guard
            let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
        else {
            return nil
        }
        let size = symbol.size
        let scale: CGFloat = 2
        guard let context = CGContext(
            data: nil,
            width: Int((size.width * scale).rounded(.up)),
            height: Int((size.height * scale).rounded(.up)),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        symbol.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { return nil }
        icons[key] = (image, size)
        return (image, size)
    }
}
