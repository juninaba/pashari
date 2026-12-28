import AppKit

final class OverlayPanel: NSPanel {
    static let windowLevel: NSWindow.Level = .screenSaver

    var onCancel: (() -> Void)?

    private var cursorRefreshTask: Task<Void, Never>?

    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        setFrame(screen.frame, display: false)

        level = Self.windowLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none

        hidesOnDeactivate = false
        worksWhenModal = true
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        // Without this explicit setting, clicks on transparent areas pass through.
        ignoresMouseEvents = false
    }

    override var canBecomeKey: Bool { true }

    static func cancelSelection() {
        for panel in NSApp.windows.compactMap({ $0 as? OverlayPanel }) where panel.isVisible {
            panel.onCancel?()
        }
    }

    override func orderOut(_ sender: Any?) {
        cursorRefreshTask?.cancel()
        cursorRefreshTask = nil
        super.orderOut(sender)
    }

    static func focus(_ panels: [OverlayPanel]) {
        for panel in panels {
            panel.cursorRefreshTask?.cancel()
            panel.cursorRefreshTask = nil
        }
        let pointer = NSEvent.mouseLocation
        let panel = panels.first { NSMouseInRect(pointer, $0.frame, false) } ?? panels.first
        panel?.makeKey()
        (panel?.firstResponder as? SelectionOverlayView)?.cursor.set()
        panel?.scheduleCursorRefresh()
    }

    private func scheduleCursorRefresh() {
        cursorRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            guard
                !Task.isCancelled,
                let self,
                isVisible,
                isKeyWindow,
                NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == windowNumber,
                let view = firstResponder as? SelectionOverlayView
            else { return }
            view.cursor.set()
        }
    }
}
