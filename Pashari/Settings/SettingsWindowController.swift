import AppKit
import SwiftUI

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let model = SettingsModel()
    private let conflicts: ShortcutConflicts

    init(conflicts: ShortcutConflicts = ShortcutConflicts()) {
        self.conflicts = conflicts
        super.init()
        conflicts.isShown = { [weak self] in self?.window?.isVisible == true }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowDidChangeScreen(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(recordingFormatDidChange(_:)),
            name: Preferences.recordingFormatDidChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(recordingAudioDidChange(_:)),
            name: Preferences.recordingAudioDidChangeNotification, object: nil
        )
        // A save can ask for another folder while Settings is open.
        NotificationCenter.default.addObserver(
            self, selector: #selector(saveDirectoryDidChange(_:)),
            name: Preferences.saveDirectoryDidChangeNotification, object: nil
        )
    }

    @objc private func recordingFormatDidChange(_ notification: Notification) {
        model.reloadRecordingFormat()
    }

    @objc private func recordingAudioDidChange(_ notification: Notification) {
        model.reloadRecordingAudio()
    }

    @objc private func saveDirectoryDidChange(_ notification: Notification) {
        reloadSaveDirectory()
    }

    /// The drive with the save folder on it can come or go while Settings is
    /// open behind other windows.
    func windowDidBecomeKey(_ notification: Notification) {
        reloadSaveDirectory()
    }

    private func reloadSaveDirectory() {
        let wasAvailable = model.isSaveDirectoryAvailable
        model.reloadSaveDirectory()
        if model.isSaveDirectoryAvailable != wasAvailable { fitToScreen() }
    }

    func show() {
        model.reload()
        conflicts.refresh()
        let screen = NSScreen.underMouse ?? NSScreen.main
        if window == nil {
            let hostingController = NSHostingController(rootView: SettingsView(model: model, conflicts: conflicts))
            let window = NSWindow(contentViewController: hostingController)
            window.title = String(localized: "Pashari Settings")
            window.styleMask = [.titled, .closable]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.backgroundColor = EditorStyle.header
            window.isReleasedWhenClosed = false
            Self.addHeader(to: window)
            Self.fit(window, in: screen?.visibleFrame)
            if let screen {
                window.center(on: screen)
            } else {
                window.center()
            }
            self.window = window
            window.delegate = self
        } else if let window {
            let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
            let movesToScreen = !window.isVisible && screen?.frame.contains(center) == false
            let targetScreen = movesToScreen ? screen : window.screen ?? screen
            Self.fit(window, in: targetScreen?.visibleFrame)
            if movesToScreen, let screen {
                window.center(on: screen)
            }
        }

        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidChangeScreen(_ notification: Notification) {
        fitToScreen()
    }

    private func fitToScreen() {
        guard let window, window.isVisible, let screen = window.screen else { return }
        Self.fit(window, in: screen.visibleFrame)
    }

    /// AppKit keeps a title bar accessory clear of the window buttons, and
    /// lets it move the window like the rest of the title bar.
    static func addHeader(to window: NSWindow) {
        let header = NSHostingView(rootView: SettingsHeader())
        header.frame.size = header.fittingSize
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .leading
        accessory.view = header
        window.addTitlebarAccessoryViewController(accessory)
    }

    static func fit(_ window: NSWindow, in visibleFrame: CGRect?) {
        guard let contentView = window.contentView else { return }
        // Takes in a line that has just come or gone, such as the warning
        // about the save folder: the size below would be the old one.
        contentView.layoutSubtreeIfNeeded()
        let originalFrame = window.frame
        var size = contentView.fittingSize
        if let visibleFrame {
            size.height = min(size.height, window.contentRect(forFrameRect: visibleFrame).height)
        }
        var frame = window.frameRect(forContentRect: CGRect(origin: .zero, size: size))
        frame.origin = CGPoint(x: originalFrame.minX, y: originalFrame.maxY - frame.height)
        if let visibleFrame {
            frame.origin.y = min(max(frame.minY, visibleFrame.minY), visibleFrame.maxY - frame.height)
        }
        if frame != window.frame {
            window.setFrame(frame, display: window.isVisible)
        }
    }
}
