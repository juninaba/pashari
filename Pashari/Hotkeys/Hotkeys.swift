import Foundation
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let captureArea = Self(
        "captureArea",
        initial: .init(.two, modifiers: [.command, .shift])
    )
    static let captureWindow = Self(
        "captureWindow",
        initial: .init(.three, modifiers: [.command, .shift])
    )
    static let captureFullscreen = Self(
        "captureFullscreen",
        initial: .init(.four, modifiers: [.command, .shift])
    )
    static let captureScrollingArea = Self("captureScrollingArea")
    static let captureText = Self("captureText")
    static let recordArea = Self("recordArea")
    static let recordWindow = Self("recordWindow")
    static let recordFullscreen = Self("recordFullscreen")
}

enum Hotkeys {
    private static let actions: [(name: KeyboardShortcuts.Name, run: (CaptureCoordinator) -> Void)] = [
        (.captureArea, { $0.captureArea() }),
        (.captureWindow, { $0.captureWindow() }),
        (.captureFullscreen, { $0.captureFullscreen() }),
        (.captureScrollingArea, { $0.captureScrollingArea() }),
        (.captureText, { $0.captureText() }),
        (.recordArea, { $0.recordArea() }),
        (.recordWindow, { $0.recordWindow() }),
        (.recordFullscreen, { $0.recordFullscreen() }),
    ]

    static var names: [KeyboardShortcuts.Name] { actions.map(\.name) }

    static func validate(
        _ shortcut: KeyboardShortcuts.Shortcut,
        for name: KeyboardShortcuts.Name,
        shortcutFor: @MainActor (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? = KeyboardShortcuts.getShortcut
    ) -> KeyboardShortcuts.ValidationResult {
        let alreadyAssigned = actions.contains { action in
            action.name != name && shortcutFor(action.name) == shortcut
        }
        if alreadyAssigned {
            return .disallow(reason: String(localized: "This shortcut is already assigned to another Pashari action."))
        }
        return .allow
    }

    static func register(with captureCoordinator: CaptureCoordinator) {
        for action in actions {
            KeyboardShortcuts.onKeyDown(for: action.name) {
                action.run(captureCoordinator)
            }
        }
    }
}
