import AppKit
import KeyboardShortcuts

final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let captureCoordinator: CaptureCoordinator
    private let settingsWindowController: SettingsWindowController
    private let saveDirectory: @MainActor () -> URL?
    private let openFolder: @MainActor (URL) -> Void
    private var menu: NSMenu?
    private let activityItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let activitySeparator = NSMenuItem.separator()
    private var isMenuOpen = false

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
        menu?.delegate = self
        showActivity()
        showRecording(false)
        captureCoordinator.onRecordingChange = { [weak self] isRecording in
            self?.showRecording(isRecording)
        }
        captureCoordinator.onActivityChange = { [weak self] in
            self?.showActivity()
            self?.menu?.update()
        }
    }

    private func showRecording(_ isRecording: Bool) {
        guard let button = statusItem.button else { return }
        if isRecording {
            statusItem.menu = nil
            // The menu bar draws template images in one colour and ignores contentTintColor;
            // palette colours make the image a non-template one, so the red stays.
            button.image = NSImage(
                systemSymbolName: "stop.circle.fill",
                accessibilityDescription: String(localized: "Stop Recording")
            )?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.white, .systemRed]))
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

    private func showActivity() {
        let activity = captureCoordinator.blockingActivity
        if activity == nil, isMenuOpen, !activityItem.isHidden {
            // Hiding the row would slide another item under the pointer.
            setActivityTitle(String(localized: "Ready to capture"))
            return
        }
        setActivityTitle(activity?.title ?? "")
        activityItem.isHidden = activity == nil
        activitySeparator.isHidden = activity == nil
    }

    private func setActivityTitle(_ title: String) {
        activityItem.title = title
        // AppKit dims system colours in a disabled item, so the readable colour is spelled out.
        let color = NSColor(name: nil) { appearance in
            NSColor(white: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 1 : 0, alpha: 0.85)
        }
        activityItem.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: color]
        )
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        menu.addItem(activityItem)
        menu.addItem(activitySeparator)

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

    @objc private func openSaveFolder() {
        guard let folder = saveDirectory() else { return }
        openFolder(folder)
    }

    @objc private func showSettings() {
        settingsWindowController.show()
    }
}

extension StatusItemController: NSMenuDelegate, NSMenuItemValidation {
    func menuNeedsUpdate(_ menu: NSMenu) {
        showActivity()
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(captureArea), #selector(captureWindow), #selector(captureFullscreen),
            #selector(captureScrollingArea), #selector(captureText):
            captureCoordinator.canCapture
        case #selector(recordArea):
            captureCoordinator.canRecordArea
        case #selector(recordWindow):
            captureCoordinator.canRecordWindow
        case #selector(recordFullscreen):
            captureCoordinator.canRecordFullscreen
        default:
            true
        }
    }
}
