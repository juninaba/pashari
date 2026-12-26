import AppKit

enum TextCaptureFeedback: Equatable {
    case copied
    /// `link` is the web page that the message offers to open.
    case codesCopied(count: Int, link: URL?)
    case noText
    case captureFailed
    case recognitionFailed
    case copyFailed

    static let duration: Duration = .seconds(2)
    /// Long enough to read the address and reach the button.
    static let linkDuration: Duration = .seconds(8)
    private static var panel: NSPanel?

    private var message: String {
        switch self {
        case .copied: String(localized: "Text copied")
        case .codesCopied(1, _): String(localized: "QR code copied")
        case .codesCopied(let count, _): String(localized: "\(count) QR codes copied")
        case .noText: String(localized: "No text found")
        case .captureFailed: String(localized: "Could not capture the screen")
        case .recognitionFailed: String(localized: "Could not recognize text")
        case .copyFailed: String(localized: "Could not copy text")
        }
    }

    private var link: URL? {
        if case .codesCopied(_, let link) = self { link } else { nil }
    }

    static func dismiss() {
        panel?.orderOut(nil)
        panel = nil
    }

    func show() {
        guard let screen = NSScreen.underMouse ?? NSScreen.main else { return }
        let link = link
        let background = if let link {
            CaptureFeedbackView(message: message, link: link) {
                Self.dismiss()
                NSWorkspace.shared.open(link)
            }
        } else {
            CaptureFeedbackView(message: message)
        }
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
        panel.ignoresMouseEvents = link == nil
        panel.hidesOnDeactivate = false
        panel.contentView = background
        panel.setFrameOrigin(CGPoint(
            x: screen.visibleFrame.midX - panel.frame.width / 2,
            y: screen.visibleFrame.maxY - panel.frame.height - 12
        ))

        Self.dismiss()
        Self.panel = panel
        panel.orderFrontRegardless()
        Task {
            try? await Task.sleep(for: link == nil ? Self.duration : Self.linkDuration)
            // Leave the button in place while the pointer is on its way to it.
            while link != nil, Self.panel === panel, panel.frame.contains(NSEvent.mouseLocation) {
                try? await Task.sleep(for: .milliseconds(200))
            }
            panel.orderOut(nil)
            if Self.panel === panel { Self.panel = nil }
        }
    }
}
