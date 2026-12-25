import AppKit

/// Opens the Screen Recording list in System Settings and keeps a small guide
/// next to its window until the permission is there, the user closes the
/// guide, or System Settings quits.
final class PermissionGuideController {
    static let shared = PermissionGuideController()

    /// What the guide reads from the system. Tests replace it.
    struct Environment {
        var openSettings: () -> Void = {
            let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
            if let url = URL(string: pane) {
                NSWorkspace.shared.open(url)
            }
        }
        var settingsFrame: () -> CGRect? = { SystemSettingsWindow.frame() }
        var isSettingsRunning: () -> Bool = { SystemSettingsWindow.isRunning }
        var isSettingsFrontmost: () -> Bool = { SystemSettingsWindow.isFrontmost }
        var isGranted: () -> Bool = { CGPreflightScreenCaptureAccess() }
        var now: () -> ContinuousClock.Instant = { .now }
    }

    /// How long System Settings may take to open its window.
    private static let launchTimeout: Duration = .seconds(15)

    private let environment: Environment
    private let style: PermissionGuideStyle
    private var card: PermissionGuidePanel?
    private var arrow: PermissionGuideArrowPanel?
    private var tracking: Task<Void, Never>?
    private var startedAt: ContinuousClock.Instant?
    private var lastPermissionCheck: ContinuousClock.Instant?
    private var hasSeenSettings = false
    private var hasSeenSettingsInFront = false

    var isActive: Bool { card != nil }
    var isVisible: Bool { card?.isVisible == true }
    var cardFrame: CGRect? { card?.frame }

    init(environment: Environment = Environment(), style: PermissionGuideStyle = PermissionGuideStyle()) {
        self.environment = environment
        self.style = style
    }

    func show() {
        prepare()
        environment.openSettings()
        tracking = Task { [weak self] in
            // Nothing announces that another app's window has moved, so
            // look often enough for the guide to keep up with a drag.
            while !Task.isCancelled, let self, self.isActive {
                self.update()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    /// Sets the guide up without opening System Settings or following it.
    func prepare() {
        close()
        let card = PermissionGuidePanel(style: style)
        card.onClose = { [weak self] in
            Log.guide.info("Closed by the user")
            self?.close()
        }
        card.onDragStart = { [weak self] in self?.arrow?.orderOut(nil) }
        self.card = card
        arrow = style == .dragIcon ? PermissionGuideArrowPanel() : nil
        startedAt = environment.now()
    }

    func close() {
        tracking?.cancel()
        tracking = nil
        card?.close()
        card = nil
        arrow?.close()
        arrow = nil
        startedAt = nil
        lastPermissionCheck = nil
        hasSeenSettings = false
        hasSeenSettingsInFront = false
    }

    /// Follows the window once. A drag from the card must not lose its
    /// window, so nothing changes while one runs.
    func update() {
        guard let card, let startedAt, !card.isDragging else { return }
        let now = environment.now()

        if lastPermissionCheck.map({ now - $0 >= .seconds(1) }) ?? true {
            lastPermissionCheck = now
            if environment.isGranted() {
                Log.guide.info("Screen Recording was granted")
                close()
                return
            }
        }

        guard let settingsFrame = environment.settingsFrame() else {
            hide()
            let gaveUp = hasSeenSettings
                ? !environment.isSettingsRunning()
                : now - startedAt > Self.launchTimeout
            if gaveUp {
                Log.guide.info("System Settings is gone")
                close()
            }
            return
        }
        hasSeenSettings = true

        // Stay out of the way while the user works in another app. Until
        // System Settings has come to the front once, it may still be
        // on its way there.
        let isInFront = environment.isSettingsFrontmost()
        hasSeenSettingsInFront = hasSeenSettingsInFront || isInFront
        guard isInFront || !hasSeenSettingsInFront else {
            hide()
            return
        }
        place(card, beside: settingsFrame)
    }

    private func place(_ card: PermissionGuidePanel, beside settingsFrame: CGRect) {
        guard let visibleFrame = Self.screen(for: settingsFrame)?.visibleFrame else { return }
        let layout = PermissionGuideLayout(
            cardSize: card.frame.size,
            settingsFrame: settingsFrame,
            visibleFrame: visibleFrame
        )
        if card.frame != layout.cardFrame {
            card.setFrame(layout.cardFrame, display: true)
        }
        if !card.isVisible {
            Log.guide.info("Showing beside \(String(describing: settingsFrame), privacy: .public)")
            card.orderFrontRegardless()
        }
        if let arrowFrame = layout.arrowFrame {
            arrow?.show(in: arrowFrame)
        } else {
            arrow?.orderOut(nil)
        }
    }

    private func hide() {
        card?.orderOut(nil)
        arrow?.orderOut(nil)
    }

    /// The display that holds most of the window.
    private static func screen(for frame: CGRect) -> NSScreen? {
        func overlap(_ screen: NSScreen) -> CGFloat {
            let shared = screen.frame.intersection(frame)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return NSScreen.screens.max { overlap($0) < overlap($1) }
    }
}
