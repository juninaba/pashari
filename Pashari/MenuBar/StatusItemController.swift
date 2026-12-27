import AppKit
import KeyboardShortcuts

final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let captureCoordinator: CaptureCoordinator
    private let settingsWindowController: SettingsWindowController
    private let saveDirectory: @MainActor () -> URL?
    private let openFolder: @MainActor (URL) -> Void
    private var menu: NSMenu?

    init(
        captureCoordinator: CaptureCoordinator,
        settingsWindowController: SettingsWindowController,
        saveDirectory: @escaping @MainActor () -> URL? = { SaveFolder.resolve() },
        openFolder: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.captureCoordinator = captureCoordinator
        self.settingsWindowController = settingsWindowController
        self.saveDirectory = saveDirectory
        self.openFolder = openFolder
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        menu = makeMenu()
        showRecording(false)
        captureCoordinator.onRecordingChange = { [weak self] isRecording in
            self?.showRecording(isRecording)
        }
    }

    /// While recording, the icon is a stop button: a click stops at once,
    /// without the menu.
    private func showRecording(_ isRecording: Bool) {
        guard let button = statusItem.button else { return }
        if isRecording {
            statusItem.menu = nil
            button.image = NSImage(
                systemSymbolName: "stop.circle",
                accessibilityDescription: String(localized: "Stop Recording")
            )
            button.toolTip = String(localized: "Stop Recording")
            button.target = self
            button.action = #selector(stopRecording)
        } else {
            button.image = NSImage(
                systemSymbolName: "camera.viewfinder",
                accessibilityDescription: "Pashari"
            )
            button.toolTip = nil
            button.action = nil
            statusItem.menu = menu
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        menu.addItem(
            makeItem(String(localized: "Capture Area"), #selector(captureArea), shortcut: .captureArea)
        )
        menu.addItem(
            makeItem(String(localized: "Capture Window"), #selector(captureWindow), shortcut: .captureWindow)
        )
        menu.addItem(
            makeItem(
                String(localized: "Capture Fullscreen"),
                #selector(captureFullscreen),
                shortcut: .captureFullscreen
            )
        )
        menu.addItem(
            makeItem(
                String(localized: "Capture Scrolling Area"),
                #selector(captureScrollingArea),
                shortcut: .captureScrollingArea
            )
        )
        menu.addItem(
            makeItem(String(localized: "Capture Text"), #selector(captureText), shortcut: .captureText)
        )

        menu.addItem(.separator())

        menu.addItem(makeItem(String(localized: "Record Area"), #selector(recordArea), shortcut: .recordArea))
        menu.addItem(makeItem(String(localized: "Record Window"), #selector(recordWindow), shortcut: .recordWindow))
        menu.addItem(makeItem(
            String(localized: "Record Fullscreen"), #selector(recordFullscreen), shortcut: .recordFullscreen
        ))

        menu.addItem(.separator())

        menu.addItem(makeItem(String(localized: "Open Save Folder"), #selector(openSaveFolder)))
        let settingsItem = makeItem(String(localized: "Settings…"), #selector(showSettings))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        menu.addItem(
            withTitle: String(localized: "Quit Pashari"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        return menu
    }

    private func makeItem(
        _ title: String,
        _ action: Selector,
        shortcut: KeyboardShortcuts.Name? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.setShortcut(for: shortcut)
        return item
    }

    @objc private func captureArea() {
        captureCoordinator.captureArea()
    }

    @objc private func captureWindow() {
        captureCoordinator.captureWindow()
    }

    @objc private func captureFullscreen() {
        captureCoordinator.captureFullscreen()
    }

    @objc private func captureScrollingArea() {
        captureCoordinator.captureScrollingArea()
    }

    @objc private func captureText() {
        captureCoordinator.captureText()
    }

    @objc private func recordArea() {
        captureCoordinator.recordArea()
    }

    @objc private func recordWindow() {
        captureCoordinator.recordWindow()
    }

    @objc private func recordFullscreen() {
        captureCoordinator.recordFullscreen()
    }

    @objc private func stopRecording() {
        captureCoordinator.stopRecording()
    }

    /// The folder Settings shows under Save to, read on each click so that
    /// it follows a change there. When that folder is gone, this asks for
    /// another one, as saving does.
    @objc private func openSaveFolder() {
        guard let folder = saveDirectory() else { return }
        openFolder(folder)
    }

    @objc private func showSettings() {
        settingsWindowController.show()
    }
}
