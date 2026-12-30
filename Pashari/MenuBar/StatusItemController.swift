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
    private lazy var unpinAllItem = makeItem("", #selector(unpinAll), symbol: "pin.slash")
    private let recordingOptions: RecordingOptionsMenu
    private var isMenuOpen = false

    init(
        captureCoordinator: CaptureCoordinator,
        settingsWindowController: SettingsWindowController,
        recordingOptions: RecordingOptionsMenu = RecordingOptionsMenu(),
        saveDirectory: @escaping @MainActor () -> URL? = { SaveFolder.resolve() },
        openFolder: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.captureCoordinator = captureCoordinator
        self.settingsWindowController = settingsWindowController
        self.recordingOptions = recordingOptions
        self.saveDirectory = saveDirectory
        self.openFolder = openFolder
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        menu = makeMenu()
        menu?.delegate = self
        showActivity()
        showRecordingOptions()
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

    private func showRecordingOptions() {
        recordingOptions.refresh()
        setSymbol(recordingOptions.symbol, on: recordingOptions.item)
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

    private func showPinCount() {
        let count = captureCoordinator.pinController?.panels.count ?? 0
        unpinAllItem.title = count == 1
            ? String(localized: "Unpin 1 Screenshot")
            : String(localized: "Unpin All \(count) Screenshots")
        unpinAllItem.isHidden = count == 0
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        menu.addItem(activityItem)
        menu.addItem(activitySeparator)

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
            String(localized: "Copy Text from Screen"), #selector(captureText), shortcut: .captureText,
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
        menu.addItem(recordingOptions.item)

        menu.addItem(.separator())

        menu.addItem(unpinAllItem)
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

    @objc private func unpinAll() {
        captureCoordinator.pinController?.unpinAll()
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
        showPinCount()
        showRecordingOptions()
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
