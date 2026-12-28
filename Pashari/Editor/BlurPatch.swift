import CoreImage

/// The blurred pixels for one blur mark, or for several that touch.
struct BlurPatch {
    let rect: CGRect
    let image: CGImage
    let imageRect: CGRect

    private static let joiningDistance: CGFloat = 4

    /// Marks that touch count as one, so a heading covered in thin strips
    /// is blurred for the height of the heading, not of each strip.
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
        group.insetBy(dx: -joiningDistance, dy: -joiningDistance).intersects(rect)
    }

    /// In points. Covered text is at most as tall as the mark, and stays
    /// readable unless the blur grows with it.
    static func sigma(for rect: CGRect) -> CGFloat {
        10 + rect.height * 0.7
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func render(_ rect: CGRect, of screenshot: Screenshot) -> BlurPatch? {
        let input = CIImage(cgImage: screenshot.image)
        let scale = screenshot.scale
        let height = input.extent.height
        let source = CGRect(
            x: rect.minX * scale, y: height - rect.maxY * scale,
            width: rect.width * scale, height: rect.height * scale
        ).integral.intersection(input.extent)
        guard !source.isEmpty else { return nil }

        // Core Image is slow and inexact with a large sigma, so blur a small
        // copy. A soft result needs few pixels too, except to follow the
        // outline of a cutout.
        let sigma = sigma(for: rect) * scale
        let reduction = min(16 / sigma, 1)
        let detail = screenshot.isCutout ? 1 : min(64 / sigma, 1)
        // The margin leaves no gap at the edges when zoomed out.
        let extent = source.applying(CGAffineTransform(scaleX: detail, y: detail))
            .insetBy(dx: -16, dy: -16)
            .integral
        // Only the covered pixels go in: colours beside them stay out.
        var output = input
            .cropped(to: source)
            .clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: reduction, y: reduction), highQualityDownsample: true)
            .applyingGaussianBlur(sigma: Double(sigma * reduction))
            .transformed(by: CGAffineTransform(scaleX: detail / reduction, y: detail / reduction))
            .cropped(to: extent)
        if screenshot.isCutout {
            output = output.unpremultiplyingAlpha()
                .settingAlphaOne(in: extent)
                .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: input])
        }
        guard let image = context.createCGImage(output, from: extent) else { return nil }
        let imageRect = CGRect(
            x: extent.minX / detail / scale, y: (height - extent.maxY / detail) / scale,
            width: extent.width / detail / scale, height: extent.height / detail / scale
        )
        return BlurPatch(rect: rect, image: image, imageRect: imageRect)
    }
}
