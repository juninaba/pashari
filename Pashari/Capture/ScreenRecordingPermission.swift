import CoreGraphics
import Foundation

enum ScreenRecordingPermission {
    private static let hasAskedKey = "hasAskedForScreenRecordingPermission"

    static func ensureGranted() -> Bool {
        let defaults = UserDefaults.standard
        var hasAsked = defaults.bool(forKey: hasAskedKey)
        let granted = ensureGranted(
            isGranted: CGPreflightScreenCaptureAccess,
            request: CGRequestScreenCaptureAccess,
            showInstructions: { PermissionGuideController.shared.show() },
            hasAsked: &hasAsked
        )
        defaults.set(hasAsked, forKey: hasAskedKey)
        return granted
    }

    static func ensureGranted(
        isGranted: () -> Bool,
        request: () -> Bool,
        showInstructions: () -> Void,
        hasAsked: inout Bool
    ) -> Bool {
        if isGranted() {
            return true
        }

        if request() {
            return true
        }

        if !hasAsked {
            hasAsked = true
            return false
        }
        showInstructions()
        return false
    }
}
