import AppKit

extension NSCursor {
    /// System cursors (`.crosshair`, `.openHand`, `.frameResize`, and so on)
    /// fail to replace the arrow inside Pashari's `.nonactivatingPanel`
    /// overlays on macOS 26 when Pashari is not the active app, whereas
    /// custom image cursors such as `NSCursor.camera` take effect reliably.
    /// Copying a system cursor's bitmaps into a fresh `NSImage` keeps the
    /// native artwork and hot spot while taking the custom-cursor path.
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
            // Keep the point size fixed so Retina bitmaps stay sharp instead
            // of rendering at twice their intended size.
            bitmap.size = size
            image.addRepresentation(bitmap)
            addedRepresentation = true
        }
        guard addedRepresentation else { return source }
        return NSCursor(image: image, hotSpot: source.hotSpot)
    }
}
