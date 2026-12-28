import AppKit

final class PermissionGuideController {
    static let shared = PermissionGuideController()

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

    private static let hiddenTimeout: Duration = .seconds(120)

    private let environment: Environment
    private let style: PermissionGuideStyle
    private var card: PermissionGuidePanel?
    private var arrow: PermissionGuideArrowPanel?
    private var tracking: Task<Void, Never>?
    private var lastPermissionCheck: ContinuousClock.Instant?
    private var hiddenSince: ContinuousClock.Instant?
    private var hasBeenShown = false

    var isActive: Bool { card != nil }
    var isVisible: Bool { card?.isVisible == true }
    var cardFrame: CGRect? { card?.frame }

    init(environment: Environment = Environment(), style: PermissionGuideStyle = PermissionGuideStyle()) {
        self.environment = environment
        self.style = style
    }

    /// Without `openingSettings`, it waits for the user to open them, as
    /// macOS's own prompt offers.
    func show(openingSettings: Bool = true) {
        guard card?.isDragging != true else { return }
        prepare()
        if openingSettings {
            environment.openSettings()
        }
        tracking = Task { [weak self] in
            while !Task.isCancelled, let self, self.isActive {
                self.update()
                try? await Task.sleep(for: .milliseconds(self.isVisible ? 33 : 500))
            }
        }
    }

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
        hiddenSince = environment.now()
    }

    func close() {
        tracking?.cancel()
        tracking = nil
        card?.close()
        card = nil
        arrow?.close()
        arrow = nil
        lastPermissionCheck = nil
        hiddenSince = nil
        hasBeenShown = false
    }

    func update() {
        guard let card, !card.isDragging else { return }
        let now = environment.now()

        if let hiddenSince, now - hiddenSince > Self.hiddenTimeout {
            Log.guide.info("Hidden for too long")
            close()
            return
        }
        if lastPermissionCheck.map({ now - $0 >= .seconds(1) }) ?? true {
            lastPermissionCheck = now
            if environment.isGranted() {
                Log.guide.info("Screen Recording was granted")
                close()
                return
            }
        }

        if environment.isSettingsFrontmost(), let settingsFrame = environment.settingsFrame() {
            hiddenSince = nil
            place(card, beside: settingsFrame)
            if !hasBeenShown {
                hasBeenShown = true
                card.announce()
            }
            return
        }
        card.orderOut(nil)
        arrow?.orderOut(nil)
        hiddenSince = hiddenSince ?? now
        if hasBeenShown, !environment.isSettingsRunning() {
            Log.guide.info("System Settings is gone")
            close()
        }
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

    private static func screen(for frame: CGRect) -> NSScreen? {
        func overlap(_ screen: NSScreen) -> CGFloat {
            let shared = screen.frame.intersection(frame)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return NSScreen.screens.max { overlap($0) < overlap($1) }
    }
}
