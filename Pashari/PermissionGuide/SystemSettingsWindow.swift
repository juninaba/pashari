import AppKit

/// Finds the window of System Settings. The window server tells every app
/// where windows are; only their titles and contents need a permission.
enum SystemSettingsWindow {
    static let bundleIdentifier = "com.apple.systempreferences"

    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    static var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleIdentifier
    }

    /// The window's frame in AppKit's coordinates, or nil while it is not on
    /// screen.
    static func frame() -> CGRect? {
        let processIDs = Set(
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
                .map(\.processIdentifier)
        )
        guard
            !processIDs.isEmpty,
            let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID
            ) as? [[CFString: Any]],
            let frame = mainWindowFrame(in: windows, ownedBy: processIDs)
        else {
            return nil
        }
        return ScreenGeometry.flipped(frame, primaryScreenHeight: ScreenGeometry.primaryScreenHeight)
    }

    /// The largest ordinary window. Sheets, such as the one that asks for a
    /// password, are windows of their own.
    static func mainWindowFrame(in windows: [[CFString: Any]], ownedBy processIDs: Set<pid_t>) -> CGRect? {
        windows
            .compactMap { window -> CGRect? in
                guard
                    let owner = window[kCGWindowOwnerPID] as? pid_t,
                    processIDs.contains(owner),
                    window[kCGWindowLayer] as? Int == 0,
                    window[kCGWindowAlpha] as? Double ?? 1 > 0,
                    let bounds = window[kCGWindowBounds] as? NSDictionary,
                    let frame = CGRect(dictionaryRepresentation: bounds),
                    frame.width > 320, frame.height > 240
                else {
                    return nil
                }
                return frame
            }
            .max { $0.width * $0.height < $1.width * $1.height }
    }
}
