import AppKit
import Carbon.HIToolbox

final class RecordingAreaView: SelectionOverlayView {
    var frameRect: CGRect? {
        didSet {
            if frameRect != oldValue { needsDisplay = true }
        }
    }

    var region: ((CGPoint) -> RecordingFrameEditor.Region)?
    var onMouseDown: ((CGPoint) -> Void)?
    var onMouseDragged: ((CGPoint) -> Void)?
    var onMouseUp: (() -> Void)?
    var onRecord: (() -> Void)?
    // The key overlay gets mouse moves even while the pointer is over the control panel.
    var controlsCursor: (() -> NSCursor?)?

    private var pointer: CGPoint?
    private var isMoving = false

    static let handleDiameter: CGFloat = 9

    override var isFlipped: Bool { true }

    override var cursor: NSCursor {
        if let controlsCursor = controlsCursor?() { return controlsCursor }
        guard let pointer, let region = region?(pointer) else { return .overlayCrosshair }
        switch region {
        case .outside:
            return .overlayCrosshair
        case .inside:
            return isMoving ? .overlayClosedHand : .overlayOpenHand
        case .handle(let handle):
            return Self.cursor(for: handle)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        context.setFillColor(NSColor.black.withAlphaComponent(0.3).cgColor)
        guard let frameRect else {
            context.fill(bounds)
            return
        }
        context.addRect(bounds)
        context.addRect(frameRect)
        context.fillPath(using: .evenOdd)

        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(1)
        context.stroke(frameRect.insetBy(dx: -0.5, dy: -0.5))

        let diameter = Self.handleDiameter
        for point in Self.handlePoints(of: frameRect) {
            let circle = CGRect(x: point.x - diameter / 2, y: point.y - diameter / 2, width: diameter, height: diameter)
            context.setFillColor(NSColor.white.cgColor)
            context.fillEllipse(in: circle)
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.35).cgColor)
            context.strokeEllipse(in: circle.insetBy(dx: 0.5, dy: 0.5))
        }
    }

    static func handlePoints(of rect: CGRect) -> [CGPoint] {
        [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY),
        ]
    }

    override func mouseMoved(with event: NSEvent) {
        pointer = location(of: event)
        super.mouseMoved(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = location(of: event)
        pointer = point
        isMoving = region?(point) == .inside
        cursor.set()
        onMouseDown?(point)
    }

    override func mouseDragged(with event: NSEvent) {
        onMouseDragged?(location(of: event))
    }

    override func mouseUp(with event: NSEvent) {
        isMoving = false
        onMouseUp?()
        pointer = location(of: event)
        cursor.set()
    }

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            onRecord?()
        default:
            super.keyDown(with: event)
        }
    }

    private func location(of event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private static func cursor(for handle: RecordingFrameEditor.Handle) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition = switch handle {
            case .topLeft: .topLeft
            case .top: .top
            case .topRight: .topRight
            case .right: .right
            case .bottomRight: .bottomRight
            case .bottom: .bottom
            case .bottomLeft: .bottomLeft
            case .left: .left
            }
            return .overlayFrameResize(position: position)
        }
        switch handle {
        case .left, .right: return .overlayResizeLeftRight
        case .top, .bottom: return .overlayResizeUpDown
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return .overlayCrosshair
        }
    }
}
