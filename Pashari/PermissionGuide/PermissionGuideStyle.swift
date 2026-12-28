import Foundation

enum PermissionGuideStyle {
    case dragIcon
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
