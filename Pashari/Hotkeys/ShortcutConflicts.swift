import AppKit
import KeyboardShortcuts
import Observation

@Observable
final class ShortcutConflicts {
    static let shortcutDidChange = Notification.Name("Pashari.shortcutDidChange")

    private(set) var names: Set<KeyboardShortcuts.Name> = []

    @ObservationIgnored var isShown: () -> Bool = { true }

    @ObservationIgnored var onOpenMacOSShortcuts: (() -> Void)?

    private let isTaken: @MainActor (KeyboardShortcuts.Name) -> Bool
    private let openKeyboardSettings: @MainActor () -> Void

    init(
        isTaken: @escaping @MainActor (KeyboardShortcuts.Name) -> Bool = isTakenByMacOS,
        openKeyboardSettings: @escaping @MainActor () -> Void = openKeyboardSettings
    ) {
        self.isTaken = isTaken
        self.openKeyboardSettings = openKeyboardSettings
        // macOS does not announce changes to its shortcuts, so check on app switches.
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(refreshIfShown(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshIfShown(_:)), name: Self.shortcutDidChange, object: nil
        )
    }

    func refresh() {
        let names = Set(Hotkeys.names.filter(isTaken))
        if names != self.names {
            self.names = names
        }
    }

    func openMacOSShortcuts() {
        onOpenMacOSShortcuts?()
        openKeyboardSettings()
    }

    @objc private func refreshIfShown(_ notification: Notification) {
        guard isShown() else { return }
        refresh()
    }

    private static func openKeyboardSettings() {
        PermissionGuideController.shared.close()
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func isTakenByMacOS(_ name: KeyboardShortcuts.Name) -> Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "pretendShortcutConflicts") {
            return name.shortcut != nil && [.captureWindow, .captureFullscreen].contains(name)
        }
        #endif
        return name.shortcut?.isTakenBySystem == true
    }
}
