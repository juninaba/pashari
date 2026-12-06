import AppKit

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    static var underMouse: NSScreen? {
        let screens = Self.screens
        let location = NSEvent.mouseLocation
        return index(containing: location, in: screens.map(\.frame)).map { screens[$0] }
    }

    /// The screen holding `point` in AppKit coordinates. Prefers the half-open
    /// `NSMouseInRect` hit so adjacent displays never both match a shared edge,
    /// then relaxes only the outer boundary axes so a shared corner stays on
    /// the same display as its shared edge.
    static func index(containing point: CGPoint, in frames: [CGRect]) -> Int? {
        if let exact = frames.firstIndex(where: { NSMouseInRect(point, $0, false) }) {
            return exact
        }
        if let bottomEdge = frames.firstIndex(where: {
            !$0.isEmpty
                && point.x >= $0.minX && point.x < $0.maxX
                && point.y >= $0.minY && point.y <= $0.maxY
        }) {
            return bottomEdge
        }
        if let rightEdge = frames.firstIndex(where: {
            !$0.isEmpty
                && point.x >= $0.minX && point.x <= $0.maxX
                && point.y > $0.minY && point.y <= $0.maxY
        }) {
            return rightEdge
        }
        return frames.firstIndex {
            !$0.isEmpty
                && point.x >= $0.minX && point.x <= $0.maxX
                && point.y >= $0.minY && point.y <= $0.maxY
        }
    }
}
