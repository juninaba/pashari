import Foundation

/// How to add Pashari to the list in System Settings when it is missing.
enum PermissionGuideStyle {
    /// Drag the app's icon into the list.
    case dragIcon
    /// Click the + button under the list. Since macOS 27.3 the lists take no
    /// dragged apps.
    case addButton

    init(systemVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) {
        let takesNoDrops = (systemVersion.majorVersion, systemVersion.minorVersion) >= (27, 3)
        self = takesNoDrops ? .addButton : .dragIcon
    }

    var hint: String {
        switch self {
        case .dragIcon: String(localized: "Not listed? Drag this icon into the upper list.")
        case .addButton: String(localized: "Not listed? Add it with + under the upper list.")
        }
    }
}
