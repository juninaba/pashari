import CoreImage

struct BlurPatch {
    let rect: CGRect
    let image: CGImage
    let imageRect: CGRect

    private static let joiningDistance: CGFloat = 4

    static func rects(for annotations: [Annotation]) -> [CGRect] {
        var groups: [CGRect] = []
        for annotation in annotations {
            guard case .blur(var rect) = annotation.shape else { continue }
            while let index = groups.firstIndex(where: { covers($0, rect) }) {
                rect = rect.union(groups.remove(at: index))
            }
            groups.append(rect)
        }
        return groups
    }

    func covers(_ rect: CGRect) -> Bool {
        Self.covers(self.rect, rect)
    }

    private static func covers(_ group: CGRect, _ rect: CGRect) -> Bool {
        !group.insetBy(dx: -joiningDistance, dy: -joiningDistance).intersection(rect).isNull
    }

    static func sigma(for rect: CGRect) -> CGFloat {
        10 + rect.height * 0.7
    }

    static func pixels(under rect: CGRect, in screenshot: Screenshot) -> CGRect {
        let scale = screenshot.scale
        return CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
            .snappedToPixels(scale: 1)
            .intersection(CGRect(x: 0, y: 0, width: screenshot.image.width, height: screenshot.image.height))
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func render(_ rect: CGRect, of screenshot: Screenshot) -> BlurPatch? {
        let input = CIImage(cgImage: screenshot.image)
        let scale = screenshot.scale
        let height = input.extent.height
        let pixels = pixels(under: rect, in: screenshot)
        guard !pixels.isEmpty else { return nil }
        let source = CGRect(x: pixels.minX, y: height - pixels.maxY, width: pixels.width, height: pixels.height)

        let extent = source.insetBy(dx: -16, dy: -16).intersection(input.extent)

        let sigma = sigma(for: rect) * scale
        let reduction = min(16 / sigma, 1)
        let shrink = CGAffineTransform(scaleX: reduction, y: reduction)
        var output = input
            .cropped(to: source)
            .clampedToExtent()
            .transformed(by: shrink, highQualityDownsample: true)
            .applyingGaussianBlur(sigma: Double(sigma * reduction))
            .unpremultiplyingAlpha()
            .settingAlphaOne(in: extent.applying(shrink).insetBy(dx: -4, dy: -4))
            .transformed(by: shrink.inverted())
            .cropped(to: extent)
        if screenshot.isCutout {
            output = output.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: input])
        }
        guard let image = context.createCGImage(output, from: extent) else { return nil }
        let imageRect = CGRect(
            x: extent.minX / scale, y: (height - extent.maxY) / scale,
            width: extent.width / scale, height: extent.height / scale
        )
        return BlurPatch(rect: rect, image: image, imageRect: imageRect)
    }
}
