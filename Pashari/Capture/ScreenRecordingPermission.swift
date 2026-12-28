import CoreGraphics
import Foundation

enum ScreenRecordingPermission {
    private static let hasAskedKey = "hasAskedForScreenRecordingPermission"

    static var isGranted: Bool { CGPreflightScreenCaptureAccess() }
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

        if !hasAsked {
            hasAsked = true
            waitForSettings()
            return false
        }
        showInstructions()
        return false
    }
}
