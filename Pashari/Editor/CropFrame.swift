import CoreGraphics

/// A drag that draws a crop frame, or adjusts the one that is there. In
/// image points, on whole pixels, so that the frame shows exactly what the
/// crop will keep.
struct CropDrag {
    enum Grip: Equatable {
        case inside
        /// `edge` is the point of the frame that was taken hold of.
        case handle(Annotation.Handle, edge: CGPoint)
    }

    /// How far to either side of an edge a press takes hold of it, on screen.
    static let reach: CGFloat = 10
    /// A shorter drag is taken for a slip of the mouse, on screen.
    static let minimumSide: CGFloat = 8
    static let clickSlop: CGFloat = 3

    let start: CGPoint
    /// nil while a new frame is drawn.
    let grip: Grip?
    private let original: CGRect?
    /// nil until the drag has changed something.
    private(set) var rect: CGRect?

    init(at point: CGPoint, frame: CGRect?, magnification: CGFloat) {
        start = point
        grip = frame.flatMap { Self.grip(of: $0, at: point, magnification: magnification) }
        original = frame
    }

    static func grip(of frame: CGRect, at point: CGPoint, magnification: CGFloat) -> Grip? {
        let reach = reach / magnification
        guard frame.insetBy(dx: -reach, dy: -reach).contains(point) else { return nil }

        // A small frame keeps room in its middle to be moved by.
        let reachX = min(reach, frame.width / 4)
        let reachY = min(reach, frame.height / 4)
        let left = point.x <= frame.minX + reachX
        let right = point.x >= frame.maxX - reachX
        let top = point.y <= frame.minY + reachY
        let bottom = point.y >= frame.maxY - reachY
        let edge = CGPoint(
            x: left ? frame.minX : right ? frame.maxX : point.x,
            y: top ? frame.minY : bottom ? frame.maxY : point.y
        )
        let handle: Annotation.Handle? = switch (left, right, top, bottom) {
        case (true, _, true, _): .topLeft
        case (true, _, _, true): .bottomLeft
        case (true, _, _, _): .left
        case (_, true, true, _): .topRight
        case (_, true, _, true): .bottomRight
        case (_, true, _, _): .right
        case (_, _, true, _): .top
        case (_, _, _, true): .bottom
        default: nil
        }
        return handle.map { .handle($0, edge: edge) } ?? .inside
    }

    mutating func move(to point: CGPoint, within visible: CGRect, scale: CGFloat, magnification: CGFloat) {
        let offset = CGSize(width: point.x - start.x, height: point.y - start.y)
        switch (grip, original) {
        case (.inside, let original?):
            guard rect != nil || hypot(offset.width, offset.height) * magnification >= Self.clickSlop else { return }
            var moved = original
            moved.origin.x = min(max(original.minX + offset.width, visible.minX), visible.maxX - original.width)
            moved.origin.y = min(max(original.minY + offset.height, visible.minY), visible.maxY - original.height)
            moved.origin = moved.snappedToPixels(scale: scale).origin
            rect = moved
        case (.handle(let handle, let edge), let original?):
            let target = Annotation.clamped(
                CGPoint(x: edge.x + offset.width, y: edge.y + offset.height), to: visible
            )
            rect = Annotation.resizedRect(original, dragging: handle, to: target, square: false, within: visible)
                .snappedToPixels(scale: scale)
                .intersection(visible)
        default:
            let drawn = CGRect(
                corner: Annotation.clamped(start, to: visible),
                oppositeCorner: Annotation.clamped(point, to: visible)
            )
            let isLargeEnough = min(drawn.width, drawn.height) * magnification >= Self.minimumSide
            rect = isLargeEnough ? drawn.snappedToPixels(scale: scale).intersection(visible) : nil
        }
    }
}
