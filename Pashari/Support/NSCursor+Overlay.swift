import AppKit

extension NSCursor {
    // On macOS 26, inactive panels need custom cursors to replace the arrow.
    static let overlayArrow: NSCursor = overlayCopy(of: .arrow)
    static let overlayPointingHand: NSCursor = overlayCopy(of: .pointingHand)
    static let overlayCrosshair: NSCursor = overlayCopy(of: .crosshair)
    static let overlayOpenHand: NSCursor = overlayCopy(of: .openHand)
    static let overlayClosedHand: NSCursor = overlayCopy(of: .closedHand)
    static let overlayResizeLeftRight: NSCursor = overlayCopy(of: .resizeLeftRight)
    static let overlayResizeUpDown: NSCursor = overlayCopy(of: .resizeUpDown)

    @available(macOS 15.0, *)
    private static var overlayFrameResizeCursors: [FrameResizePosition: NSCursor] = [:]

    @available(macOS 15.0, *)
    static func overlayFrameResize(position: FrameResizePosition) -> NSCursor {
        if let cached = overlayFrameResizeCursors[position] {
            return cached
        }
        let cursor = overlayCopy(of: .frameResize(position: position, directions: .all))
        overlayFrameResizeCursors[position] = cursor
        return cursor
    }

    static func overlayCopy(of source: NSCursor) -> NSCursor {
        let sourceImage = source.image
        let size = sourceImage.size
        guard size.width > 0, size.height > 0 else { return source }

        let image = NSImage(size: size)
        var addedRepresentation = false
        for representation in sourceImage.representations {
            guard let cgImage = representation.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                continue
            }
            let bitmap = NSBitmapImageRep(cgImage: cgImage)
            bitmap.size = size
            image.addRepresentation(bitmap)
            addedRepresentation = true
        }
        guard addedRepresentation else { return source }
        return NSCursor(image: image, hotSpot: source.hotSpot)
    }
}
