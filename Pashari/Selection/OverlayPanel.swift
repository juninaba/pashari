import AppKit

/// It is an `NSPanel` with `.nonactivatingPanel`, which lets it receive mouse
/// and keyboard input without making Pashari the active app. Whatever app the
/// user was working in stays active.
final class OverlayPanel: NSPanel {
    /// Above the menu bar, the Dock and any open menus. Screenshots leave out
    /// Pashari's windows at this level (see `ScreenCapturer.ownWindowsToHide`).
    static let windowLevel: NSWindow.Level = .screenSaver

    /// Ends the owning selection session, including its other display panels.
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

        // Panels hide themselves when their app is not active. Pashari never
        // is, so that default would make the overlay vanish immediately.
        hidesOnDeactivate = false
        // An error or Quit dialog can open after selection has started.
        // Keep accepting input so the user can finish or cancel the overlay.
        worksWhenModal = true
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        // Take every click, even on parts of the overlay that are fully
        // transparent. Unless this is set explicitly, macOS hands clicks on
        // such parts to the window underneath. Window mode leaves the
        // highlighted window clear, so a click on it went to that window's
        // app, which then took the keyboard too, and Escape stopped working.
        ignoresMouseEvents = false
    }

    // Borderless windows refuse keyboard focus by default. The overlay needs
    // it to hear the Escape key.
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

    /// Gives keyboard focus to whichever of `panels` is under the pointer
    /// (or else the first), so that Escape reaches the overlay, and shows
    /// that overlay's cursor.
    ///
    /// The view sets its cursor on every pointer move, but until the pointer
    /// moves no event reaches it. That happens both when the overlay first
    /// appears and after a Space change, where the newly active app may have
    /// put its own cursor up.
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

    /// Re-applies the overlay cursor once the window server has mapped the
    /// full-screen panel above the active app underneath.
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
