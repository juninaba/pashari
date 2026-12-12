import AppKit

final class CaptureFeedbackView: NSVisualEffectView {
    private static var panel: NSPanel?

    init(message: String) {
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.sizeToFit()
        label.setFrameOrigin(CGPoint(x: 16, y: 8))
        label.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        super.init(frame: CGRect(x: 0, y: 0, width: label.frame.width + 32, height: label.frame.height + 16))

        appearance = NSAppearance(named: .darkAqua)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true

        addSubview(label)
    }

    func cover(_ rect: CGRect) {
        frame = rect
        layer?.borderColor = CGColor(gray: 1, alpha: 0.18)
        layer?.borderWidth = 1
    }

    /// Brief feedback that leaves any selection or recording running.
    func show(on screen: NSScreen?, for duration: Duration) {
        guard let screen else { return }
        blendingMode = .behindWindow
        let panel = NSPanel(
            contentRect: frame,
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
        panel.contentView = self
        panel.setFrameOrigin(CGPoint(
            x: screen.visibleFrame.midX - panel.frame.width / 2,
            y: screen.visibleFrame.maxY - panel.frame.height - 12
        ))

        Self.panel?.orderOut(nil)
        Self.panel = panel
        panel.orderFrontRegardless()
        Task {
            try? await Task.sleep(for: duration)
            panel.orderOut(nil)
            if Self.panel === panel { Self.panel = nil }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CaptureFeedbackView is created in code only")
    }
}
