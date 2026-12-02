import AppKit

enum TextCaptureFeedback {
    case copied
    case noText
    case captureFailed
    case recognitionFailed
    case copyFailed

    static let duration: Duration = .seconds(2)
    private static var panel: NSPanel?

    private var message: String {
        switch self {
        case .copied: String(localized: "Text copied")
        case .noText: String(localized: "No text found")
        case .captureFailed: String(localized: "Could not capture the screen")
        case .recognitionFailed: String(localized: "Could not recognize text")
        case .copyFailed: String(localized: "Could not copy text")
        }
    }

    func show() {
        guard let screen = NSScreen.underMouse ?? NSScreen.main else { return }
        let background = CaptureFeedbackView(message: message)
        background.blendingMode = .behindWindow

        let panel = NSPanel(
            contentRect: background.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = OverlayPanel.windowLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = background
        panel.setFrameOrigin(CGPoint(
            x: screen.visibleFrame.midX - panel.frame.width / 2,
            y: screen.visibleFrame.maxY - panel.frame.height - 12
        ))

        Self.panel?.orderOut(nil)
        Self.panel = panel
        panel.orderFrontRegardless()
        Task {
            try? await Task.sleep(for: Self.duration)
            panel.orderOut(nil)
            if Self.panel === panel { Self.panel = nil }
        }
    }
}
