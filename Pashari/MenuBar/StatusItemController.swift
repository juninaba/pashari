import AppKit
import KeyboardShortcuts

final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let captureCoordinator: CaptureCoordinator
    private let settingsWindowController: SettingsWindowController
    private let openFolder: @MainActor (URL) -> Void
    private var menu: NSMenu?

    init(
        captureCoordinator: CaptureCoordinator,
        settingsWindowController: SettingsWindowController,
        openFolder: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.captureCoordinator = captureCoordinator
        self.settingsWindowController = settingsWindowController
        self.openFolder = openFolder
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        menu = makeMenu()
        showRecording(false)
        captureCoordinator.onRecordingChange = { [weak self] isRecording in
            self?.showRecording(isRecording)
        }
    }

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

        menu.addItem(.sectionHeader(title: String(localized: "Screenshot")))
        menu.addItem(makeItem(
            String(localized: "Area"), #selector(captureArea), shortcut: .captureArea,
            symbol: "rectangle.dashed", spokenTitle: String(localized: "Capture Area")
        ))
        menu.addItem(makeItem(
            String(localized: "Window"), #selector(captureWindow), shortcut: .captureWindow,
            symbol: "macwindow", spokenTitle: String(localized: "Capture Window")
        ))
        menu.addItem(makeItem(
            String(localized: "Fullscreen"), #selector(captureFullscreen), shortcut: .captureFullscreen,
            symbol: "display", spokenTitle: String(localized: "Capture Fullscreen")
        ))
        menu.addItem(makeItem(
            String(localized: "Scrolling Area"), #selector(captureScrollingArea), shortcut: .captureScrollingArea,
            symbol: "arrow.up.and.down.square", spokenTitle: String(localized: "Capture Scrolling Area")
        ))
        menu.addItem(makeItem(
            String(localized: "Capture Text"), #selector(captureText), shortcut: .captureText,
            symbol: "text.viewfinder"
        ))

        menu.addItem(.separator())

        menu.addItem(.sectionHeader(title: String(localized: "Recording")))
        menu.addItem(makeItem(
            String(localized: "Area"), #selector(recordArea), shortcut: .recordArea,
            symbol: "rectangle.dashed", spokenTitle: String(localized: "Record Area")
        ))
        menu.addItem(makeItem(
            String(localized: "Window"), #selector(recordWindow), shortcut: .recordWindow,
            symbol: "macwindow", spokenTitle: String(localized: "Record Window")
        ))
        menu.addItem(makeItem(
            String(localized: "Fullscreen"), #selector(recordFullscreen), shortcut: .recordFullscreen,
            symbol: "display", spokenTitle: String(localized: "Record Fullscreen")
        ))

        menu.addItem(.separator())

        menu.addItem(makeItem(
            String(localized: "Open Save Folder"), #selector(openSaveFolder), symbol: "folder"
        ))
        let settingsItem = makeItem(String(localized: "Settings…"), #selector(showSettings), symbol: "gearshape")
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: String(localized: "Quit Pashari"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        setSymbol("xmark.rectangle", on: quitItem)
        menu.addItem(quitItem)

        return menu
    }

    private func makeItem(
        _ title: String,
        _ action: Selector,
        shortcut: KeyboardShortcuts.Name? = nil,
        symbol: String,
        spokenTitle: String? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        // Passing nil would also clear the ⌘ of a key equivalent set later.
        if let shortcut { item.setShortcut(for: shortcut) }
        setSymbol(symbol, on: item)
        if let spokenTitle { item.setAccessibilityTitle(spokenTitle) }
        return item
    }

    private func setSymbol(_ name: String, on item: NSMenuItem) {
        item.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        // macOS 27 hides menu images unless an item asks for its own to be visible.
        // The Xcode 26 SDK does not know this property.
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
        #endif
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

    @objc private func openSaveFolder() {
        openFolder(Preferences.saveDirectory())
    }

    @objc private func showSettings() {
        settingsWindowController.show()
    }
}
