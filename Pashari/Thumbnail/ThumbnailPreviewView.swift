import AppKit

final class ThumbnailPreviewView: NSView, NSDraggingSource {
    var fileURL: (() -> URL?)?

    var onDrop: (() -> Void)?

    var onDragEnd: (() -> Void)?

    var onClick: (() -> Void)?

    var isTorn = false

    private var image: CGImage?
    private var mouseDownEvent: NSEvent?
    private var hasMoved = false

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

    func beginDrag(with event: NSEvent) -> Bool {
        guard let url = fileURL?(), let image else { return false }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        var pictureFrame = Self.aspectFit(
            CGSize(width: image.width, height: image.height),
            in: bounds
        )
        let picture = isTorn ? ThumbnailTear.torn(image, shownIn: pictureFrame, of: bounds) ?? image : image
        let grabbed = convert(event.locationInWindow, from: nil)
        if !bounds.contains(grabbed) {
            pictureFrame.origin = CGPoint(
                x: grabbed.x - pictureFrame.width / 2,
                y: grabbed.y - pictureFrame.height / 2
            )
        }
        item.setDraggingFrame(pictureFrame, contents: NSImage(cgImage: picture, size: pictureFrame.size))
        isDragging = true
        beginDraggingSession(with: [item], event: event, source: self)
        return true
    }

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
