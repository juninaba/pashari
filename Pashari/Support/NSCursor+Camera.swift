import AppKit

extension NSCursor {
    static let camera: NSCursor = makeSymbolCursor(named: "camera.fill") ?? .arrow
    static let videoCamera: NSCursor = makeSymbolCursor(named: "video.fill") ?? .arrow

    static let cameraCursorSize = CGSize(width: 28, height: 28)

    private static func makeSymbolCursor(named symbolName: String) -> NSCursor? {
        guard
            let black = symbol(named: symbolName, color: .black),
            let white = symbol(named: symbolName, color: .white)
        else { return nil }

        let image = NSImage(size: cameraCursorSize)
        for scale in [1, 2] {
            guard let bitmap = cameraBitmap(scale: scale, black: black, white: white) else { return nil }
            image.addRepresentation(bitmap)
        }
        return NSCursor(
            image: image,
            hotSpot: NSPoint(x: cameraCursorSize.width / 2, y: cameraCursorSize.height / 2)
        )
    }

    private static func cameraBitmap(scale: Int, black: NSImage, white: NSImage) -> NSBitmapImageRep? {
        let size = cameraCursorSize
        guard
            let context = CGContext(
                data: nil,
                width: Int(size.width) * scale,
                height: Int(size.height) * scale,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }

        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

        let symbolRect = CGRect(
            origin: centeredOrigin(of: black.size, in: size),
            size: black.size
        )
        let outlineWidth: CGFloat = 1.5
        for step in 0..<12 {
            let angle = CGFloat(step) * .pi / 6
            white.draw(in: symbolRect.offsetBy(dx: cos(angle) * outlineWidth, dy: sin(angle) * outlineWidth))
        }
        black.draw(in: symbolRect)

        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = context.makeImage() else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        bitmap.size = size
        return bitmap
    }

    static func centeredOrigin(of size: CGSize, in canvas: CGSize) -> CGPoint {
        CGPoint(
            x: ((canvas.width - size.width) / 2).rounded(.down),
            y: ((canvas.height - size.height) / 2).rounded(.down)
        )
    }

    private static func symbol(named name: String, color: NSColor) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
    }
}
