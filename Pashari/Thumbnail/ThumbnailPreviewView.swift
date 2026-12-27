import AppKit

/// The part of a card that the picture can be dragged out of. It draws
/// nothing itself: the card shows the picture (see `ThumbnailCardView`).
final class ThumbnailPreviewView: NSView, NSDraggingSource {
    /// Asked when a drag starts. Returns nil while the file is not ready yet,
    /// in which case the drag does not begin.
    var fileURL: (() -> URL?)?

    /// Called after a drop that the receiving app accepted.
    var onDrop: (() -> Void)?

    /// Called when a drag ends, dropped or not.
    var onDragEnd: (() -> Void)?

    /// Called when the mouse goes up again without having dragged the
    /// picture.
    var onClick: (() -> Void)?

    /// The picture, for the image that follows the pointer while dragging.
    private var image: CGImage?
    private var mouseDownEvent: NSEvent?
    /// Whether the pointer has clearly moved since the mouse went down, also
    /// if no drag began because the file was not ready.
    private var hasMoved = false

    /// True from the start of a drag until it ends, dropped or not.
    private(set) var isDragging = false

    override init(frame: CGRect) {
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ThumbnailPreviewView is created in code only")
    }

    func show(_ image: CGImage) {
        self.image = image
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        superview?.menu(for: event)
    }

    // MARK: - Starting a drag

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let menu = menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        mouseDownEvent = event
        hasMoved = false
    }

    override func mouseUp(with event: NSEvent) {
        let isClick = mouseDownEvent != nil && !hasMoved
        mouseDownEvent = nil
        if isClick {
            onClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        // Start only after the pointer has clearly moved, so a slightly
        // shaky click is not mistaken for a drag.
        guard
            let mouseDownEvent,
            Self.distance(mouseDownEvent.locationInWindow, event.locationInWindow) >= 4
        else {
            return
        }
        hasMoved = true
        if beginDrag(with: mouseDownEvent) {
            self.mouseDownEvent = nil
        }
    }

    /// Starts dragging the picture from where `event` pressed the mouse.
    /// Returns false while the file is not ready yet.
    func beginDrag(with event: NSEvent) -> Bool {
        guard let url = fileURL?(), let image else { return false }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        var pictureFrame = Self.aspectFit(
            CGSize(width: image.width, height: image.height),
            in: bounds
        )
        // Taken by its paper, the picture comes to the pointer.
        let grabbed = convert(event.locationInWindow, from: nil)
        if !bounds.contains(grabbed) {
            pictureFrame.origin = CGPoint(
                x: grabbed.x - pictureFrame.width / 2,
                y: grabbed.y - pictureFrame.height / 2
            )
        }
        item.setDraggingFrame(pictureFrame, contents: NSImage(cgImage: image, size: pictureFrame.size))
        isDragging = true
        beginDraggingSession(with: [item], event: event, source: self)
        return true
    }

    // MARK: - NSDraggingSource

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        dragDidEnd(operation: operation)
    }

    func dragDidEnd(operation: NSDragOperation) {
        isDragging = false
        if !operation.isEmpty {
            onDrop?()
        }
        onDragEnd?()
    }

    // MARK: - Geometry

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    static func aspectFit(_ size: CGSize, in bounds: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return bounds }
        let factor = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * factor, height: size.height * factor)
        return CGRect(
            x: bounds.midX - fitted.width / 2,
            y: bounds.midY - fitted.height / 2,
            width: fitted.width,
            height: fitted.height
        )
    }
}
