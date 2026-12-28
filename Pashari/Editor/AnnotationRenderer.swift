import AppKit
import CoreImage

enum AnnotationRenderer {
    static func draw(
        _ annotations: [Annotation],
        over screenshot: Screenshot,
        blurredImage: CGImage?,
        in context: CGContext
    ) {
        let bounds = CGRect(origin: .zero, size: screenshot.pointSize)
        var laterBlurs: [CGRect] = []
        if screenshot.isCutout, blurredImage != nil {
            laterBlurs = annotations.reversed().compactMap { annotation in
                guard case .blur(let rect) = annotation.shape else { return nil }
                let pixels = context.convertToDeviceSpace(rect).snappedToPixels(scale: 1)
                return context.convertToUserSpace(pixels)
            }
        }
        let originalArea = laterBlurs.isEmpty ? nil : blurArea(bounds, outside: laterBlurs)
        drawImage(screenshot.image, in: bounds, clip: originalArea, context: context)
        var redactions: [CGRect] = []
        for var annotation in annotations {
            if screenshot.isCutout, case .redaction(let rect) = annotation.shape {
                let pixels = context.convertToDeviceSpace(rect).integral
                annotation.shape = .redaction(context.convertToUserSpace(pixels))
            }
            draw(
                annotation, imageBounds: bounds, blurredImage: blurredImage,
                redactions: redactions, laterBlurs: &laterBlurs, in: context
            )
            if case .redaction(let rect) = annotation.shape {
                redactions.append(rect)
            }
        }
    }

    private static func draw(
        _ annotation: Annotation,
        imageBounds: CGRect,
        blurredImage: CGImage?,
        redactions: [CGRect],
        laterBlurs: inout [CGRect],
        in context: CGContext
    ) {
        context.saveGState()
        defer { context.restoreGState() }

        let color = annotation.color.cgColor
        let lineWidth = annotation.size.lineWidth
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch annotation.shape {
        case .arrow(let from, let to):
            let head = arrowHead(from: from, to: to, lineWidth: lineWidth)
            context.move(to: from)
            context.addLine(to: head.base)
            context.strokePath()
            context.move(to: to)
            context.addLine(to: head.left)
            context.addLine(to: head.right)
            context.closePath()
            context.fillPath()

        case .line(let from, let to):
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()

        case .rectangle(let rect):
            context.stroke(rect)

        case .ellipse(let rect):
            context.strokeEllipse(in: rect)

        case .pen(let points):
            context.addPath(smoothPath(through: points))
            context.strokePath()

        case .text(let string, let origin):
            drawText(
                string,
                at: origin,
                attributes: textAttributes(color: annotation.color, size: annotation.size),
                in: context
            )

        case .blur(let rect):
            guard let blurredImage else { return }
            let area = laterBlurs.popLast() ?? rect
            let visible = blurArea(area, outside: redactions + laterBlurs)
            drawImage(blurredImage, in: imageBounds, clip: visible, context: context)

        case .redaction(let rect):
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fill(rect)

        case .counter(let number, let center):
            let radius = annotation.size.counterRadius
            context.fillEllipse(
                in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            )
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: radius * 1.15, weight: .bold),
                .foregroundColor: annotation.color.prefersDarkText ? NSColor.black : NSColor.white,
            ]
            let textSize = ("\(number)" as NSString).size(withAttributes: attributes)
            drawText(
                "\(number)",
                at: CGPoint(x: center.x - textSize.width / 2, y: center.y - textSize.height / 2),
                attributes: attributes,
                in: context
            )
        }
    }

    static func textAttributes(
        color: AnnotationColor,
        size: StrokeSize
    ) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.systemFont(ofSize: size.fontSize, weight: .semibold),
            .foregroundColor: NSColor(cgColor: color.cgColor) ?? .red,
        ]
    }

    static func textSize(of string: String, size: StrokeSize) -> CGSize {
        (string as NSString).size(withAttributes: textAttributes(color: .black, size: size))
    }

    struct ArrowHead: Equatable {
        var base: CGPoint
        var left: CGPoint
        var right: CGPoint
    }

    static func arrowHead(from: CGPoint, to: CGPoint, lineWidth: CGFloat) -> ArrowHead {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let length = hypot(dx, dy)
        guard length > 0 else { return ArrowHead(base: to, left: to, right: to) }

        let headLength = min(max(lineWidth * 4.5, 12), length)
        let halfWidth = headLength * 0.45
        let ux = dx / length
        let uy = dy / length
        let base = CGPoint(x: to.x - ux * headLength, y: to.y - uy * headLength)
        return ArrowHead(
            base: base,
            left: CGPoint(x: base.x - uy * halfWidth, y: base.y + ux * halfWidth),
            right: CGPoint(x: base.x + uy * halfWidth, y: base.y - ux * halfWidth)
        )
    }

    static func smoothPath(through points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            if let last = points.last { path.addLine(to: last) }
            return path
        }
        for index in 1..<(points.count - 1) {
            let current = points[index]
            let next = points[index + 1]
            let midpoint = CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2)
            path.addQuadCurve(to: midpoint, control: current)
        }
        path.addLine(to: points[points.count - 1])
        return path
    }

    /// Exclude earlier redactions so a blur never uncovers them, and any
    /// later blurs that supply the same cutout pixels.
    static func blurArea(_ rect: CGRect, outside exclusions: [CGRect]) -> CGPath {
        let excluded = CGMutablePath()
        excluded.addRects(exclusions)
        return CGPath(rect: rect, transform: nil).subtracting(excluded)
    }

    private static func drawImage(_ image: CGImage, in rect: CGRect, clip: CGPath?, context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        if let clip {
            guard !clip.isEmpty else { return }
            context.addPath(clip)
            context.clip()
        }
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
    }

    private static func drawText(
        _ string: String,
        at origin: CGPoint,
        attributes: [NSAttributedString.Key: Any],
        in context: CGContext
    ) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        (string as NSString).draw(at: origin, withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
    }

    static func blurredImage(of screenshot: Screenshot) -> CGImage? {
        let input = CIImage(cgImage: screenshot.image)
        let sigma = Double(10 * screenshot.scale)
        var output = input
            .clampedToExtent()
            .applyingGaussianBlur(sigma: sigma)
            .cropped(to: input.extent)
        if screenshot.isCutout {
            output = output.unpremultiplyingAlpha()
                .settingAlphaOne(in: input.extent)
                .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: input])
        }
        return CIContext().createCGImage(output, from: input.extent)
    }

    static func flatten(
        _ screenshot: Screenshot,
        with document: AnnotationDocument,
        blurredImage: CGImage?
    ) throws -> Screenshot {
        if blurredImage == nil, document.annotations.contains(where: \.isBlur) {
            throw CaptureError.cannotApplyEdits
        }
        let scale = screenshot.scale
        let imageBounds = CGRect(origin: .zero, size: screenshot.pointSize)
        let crop = (document.cropRect ?? imageBounds).intersection(imageBounds)
        let left = (crop.minX * scale).rounded()
        let top = (crop.minY * scale).rounded()
        let pixelWidth = Int((crop.maxX * scale).rounded() - left)
        let pixelHeight = Int((crop.maxY * scale).rounded() - top)
        guard pixelWidth > 0, pixelHeight > 0 else { throw CaptureError.cannotApplyEdits }

        var colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        if let original = screenshot.image.colorSpace, original.model == .rgb {
            colorSpace = original
        }
        guard
            let context = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            throw CaptureError.cannotApplyEdits
        }

        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -left, y: -top)
        context.scaleBy(x: scale, y: scale)

        draw(document.annotations, over: screenshot, blurredImage: blurredImage, in: context)

        guard let image = context.makeImage() else { throw CaptureError.cannotApplyEdits }
        let pixelAlignedCrop = CGRect(
            x: left / scale,
            y: top / scale,
            width: CGFloat(pixelWidth) / scale,
            height: CGFloat(pixelHeight) / scale
        )
        let screenFrame = document.cropRect == nil
            ? screenshot.screenFrame
            : screenshot.screenFrame(forImageRect: pixelAlignedCrop)
        return Screenshot(
            image: image, scale: scale, capturedAt: screenshot.capturedAt,
            screenFrame: screenFrame, isCutout: screenshot.isCutout
        )
    }
}
