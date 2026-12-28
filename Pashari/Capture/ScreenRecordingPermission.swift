import CoreGraphics
import Foundation

enum ScreenRecordingPermission {
    private static let hasAskedKey = "hasAskedForScreenRecordingPermission"

    static var isGranted: Bool { CGPreflightScreenCaptureAccess() }
    /// Whether macOS has shown its prompt, which it does only once.
    static var hasAsked: Bool { UserDefaults.standard.bool(forKey: hasAskedKey) }

    /// Returns true when capturing is allowed. Otherwise guides the user to
    /// System Settings and returns false.
    static func ensureGranted() -> Bool {
        let defaults = UserDefaults.standard
        var hasAsked = defaults.bool(forKey: hasAskedKey)
        let granted = ensureGranted(
            isGranted: CGPreflightScreenCaptureAccess,
            request: CGRequestScreenCaptureAccess,
            waitForSettings: { PermissionGuideController.shared.show(openingSettings: false) },
            showInstructions: { PermissionGuideController.shared.show() },
            hasAsked: &hasAsked
        )
        defaults.set(hasAsked, forKey: hasAskedKey)
        return granted
    }

    static func ensureGranted(
        isGranted: () -> Bool,
        request: () -> Bool,
        waitForSettings: () -> Void,
        showInstructions: () -> Void,
        hasAsked: inout Bool
    ) -> Bool {
        if isGranted() {
            return true
        }

        // Ask on every attempt, not only the first. macOS shows its prompt,
        // and adds Pashari to the list in System Settings, only while
        // Pashari is missing from that list; otherwise the request returns
        // at once. The entry can go missing later, for example through
        // `tccutil reset` or the minus button under the list. Asking only
        // once would then leave nothing there for the user to turn on.
        if request() {
            return true
        }

        // macOS does not say whether it showed its prompt. On the first
        // attempt it normally does, so that one is left to it: our guide
        // only comes up once the user goes on from there to System Settings.
        // Later attempts open that page themselves. (Right after the entry
        // went missing, both appear together; they lead to the same switch.)
        if !hasAsked {
            hasAsked = true
            waitForSettings()
            return false
        }
        showInstructions()
        return false
    }
}
