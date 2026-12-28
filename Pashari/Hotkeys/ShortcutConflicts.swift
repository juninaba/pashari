import AppKit
import KeyboardShortcuts
import Observation

/// Which of Pashari's shortcuts macOS answers to as well. Only the user can
/// change that, by turning the one in macOS off or by picking another key.
@Observable
final class ShortcutConflicts {
    /// Posted when a shortcut changes in Settings or in the first launch
    /// guide, which may both be open.
    static let shortcutDidChange = Notification.Name("Pashari.shortcutDidChange")

    private(set) var names: Set<KeyboardShortcuts.Name> = []

    /// Whether a window shows the conflicts. Looking them up takes a few
    /// milliseconds per shortcut, so other apps can come and go without it.
    @ObservationIgnored var isShown: () -> Bool = { true }

    /// Called when the user leaves for macOS's own shortcuts.
    @ObservationIgnored var onOpenMacOSShortcuts: (() -> Void)?

    private let isTaken: @MainActor (KeyboardShortcuts.Name) -> Bool
    private let openKeyboardSettings: @MainActor () -> Void

    init(
        isTaken: @escaping @MainActor (KeyboardShortcuts.Name) -> Bool = isTakenByMacOS,
        openKeyboardSettings: @escaping @MainActor () -> Void = openKeyboardSettings
    ) {
        self.isTaken = isTaken
        self.openKeyboardSettings = openKeyboardSettings
        // macOS does not announce that one of its shortcuts was turned off.
        // Look again when the user comes back from System Settings, or goes
        // from there to another app with Pashari's window still in view.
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
        // Its card would come up beside this page too.
        PermissionGuideController.shared.close()
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func isTakenByMacOS(_ name: KeyboardShortcuts.Name) -> Bool {
        #if DEBUG
        // Shows the notice even with macOS's shortcuts turned off:
        // open Pashari.app --args -pretendShortcutConflicts YES
        if UserDefaults.standard.bool(forKey: "pretendShortcutConflicts") {
            return name.shortcut != nil && [.captureWindow, .captureFullscreen].contains(name)
        }
        #endif
        return name.shortcut?.isTakenBySystem == true
    }
}
