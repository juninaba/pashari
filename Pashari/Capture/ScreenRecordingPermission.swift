import CoreGraphics
import Foundation

enum ScreenRecordingPermission {
    private static let hasAskedKey = "hasAskedForScreenRecordingPermission"

    static var isGranted: Bool { CGPreflightScreenCaptureAccess() }
    /// Whether macOS has shown its prompt, which it does only once.
    static var hasAsked: Bool { UserDefaults.standard.bool(forKey: hasAskedKey) }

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

        if request() {
            return true
        }

        // The first attempt is left to macOS's own prompt, so the guide waits
        // until the user goes on from there to System Settings.
        if !hasAsked {
            hasAsked = true
            waitForSettings()
            return false
        }
        showInstructions()
        return false
    }
}
