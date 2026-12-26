import AppKit

/// A measured width or height, kept on the picture with its length in the
/// image's own pixels.
struct PixelDimension: Equatable {
    /// The left or top end, and the right or bottom one, in image points.
    var from: CGPoint
    var to: CGPoint
    /// Pixels per point of the measured image.
    let scale: CGFloat
    /// The part of the picture shown when it was measured. The label stays
    /// inside it next to an edge.
    var frame: CGRect

    var isHorizontal: Bool { from.y == to.y }

    var pixels: Int {
        Int((max(to.x - from.x, to.y - from.y) * scale).rounded())
    }

    var label: String { "\(pixels) px" }

    func translated(by offset: CGSize) -> PixelDimension {
        var copy = self
        copy.from = CGPoint(x: from.x + offset.width, y: from.y + offset.height)
        copy.to = CGPoint(x: to.x + offset.width, y: to.y + offset.height)
        copy.frame = frame.offsetBy(dx: offset.width, dy: offset.height)
        return copy
    }

    // MARK: - Layout

    struct Style {
        var thickness: CGFloat
        var fontSize: CGFloat

        var tickLength: CGFloat { thickness * 3 + 6 }
        var font: NSFont { .monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold) }

        init(thickness: CGFloat, fontSize: CGFloat) {
            self.thickness = thickness
            self.fontSize = fontSize
        }

        init(size: StrokeSize) {
            self.init(thickness: size.lineWidth / 2, fontSize: size.fontSize * 0.75)
        }
    }

    struct Layout {
        /// The line and the ticks at its ends. They fill the measured pixels
        /// and never reach past them.
        var bars: [CGRect]
        var labelBox: CGRect
        var textOrigin: CGPoint

        var bounds: CGRect { bars.reduce(labelBox) { $0.union($1) } }
    }

    func layout(size: StrokeSize) -> Layout {
        var layout = Self.layout(from: from, to: to, label: label, style: Style(size: size), within: frame)
        // On whole pixels the ends stay sharp.
        layout.bars = layout.bars.map { $0.snappedToPixels(scale: scale) }
        return layout
    }

    static func layout(
        from: CGPoint, to: CGPoint, label: String, style: Style, within frame: CGRect
    ) -> Layout {
        let isHorizontal = from.y == to.y
        let length = isHorizontal ? to.x - from.x : to.y - from.y
        let thickness = style.thickness
        let reach = style.tickLength / 2

        /// `along` runs from 0 at `from`, `across` from 0 on the line.
        func bar(along: ClosedRange<CGFloat>, across: CGFloat) -> CGRect {
            let extent = along.upperBound - along.lowerBound
            return isHorizontal
                ? CGRect(x: from.x + along.lowerBound, y: from.y - across, width: extent, height: across * 2)
                : CGRect(x: from.x - across, y: from.y + along.lowerBound, width: across * 2, height: extent)
        }
        // With no room between the ticks, a solid bar marks the few pixels.
        let bars = length < thickness * 3
            ? [bar(along: 0...length, across: reach)]
            : [
                bar(along: 0...length, across: thickness / 2),
                bar(along: 0...thickness, across: reach),
                bar(along: (length - thickness)...length, across: reach),
            ]

        let textSize = (label as NSString).size(withAttributes: [.font: style.font])
        let padding = CGSize(width: style.fontSize * 0.45, height: style.fontSize * 0.12)
        let box = CGSize(width: textSize.width + padding.width * 2, height: textSize.height + padding.height * 2)
        let distance = reach + style.fontSize * 0.25
        var origin: CGPoint
        if isHorizontal {
            origin = CGPoint(x: (from.x + to.x - box.width) / 2, y: from.y - distance - box.height)
            if origin.y < frame.minY { origin.y = from.y + distance }
        } else {
            origin = CGPoint(x: from.x + distance, y: (from.y + to.y - box.height) / 2)
            if origin.x + box.width > frame.maxX { origin.x = from.x - distance - box.width }
        }
        origin.x = max(min(origin.x, frame.maxX - box.width), frame.minX)
        origin.y = max(min(origin.y, frame.maxY - box.height), frame.minY)
        return Layout(
            bars: bars,
            labelBox: CGRect(origin: origin, size: box),
            textOrigin: CGPoint(x: origin.x + padding.width, y: origin.y + padding.height)
        )
    }

    // MARK: - Drawing

    func draw(color: AnnotationColor, size: StrokeSize, in context: CGContext) {
        Self.draw(
            layout(size: size), label: label, font: Style(size: size).font,
            color: color.cgColor, textColor: color.prefersDarkText ? .black : .white, in: context
        )
    }

    static func draw(
        _ layout: Layout, label: String, font: NSFont, color: CGColor, textColor: NSColor, in context: CGContext
    ) {
        fill(layout, color: color, in: context)
        AnnotationRenderer.drawText(
            label, at: layout.textOrigin, attributes: [.font: font, .foregroundColor: textColor], in: context
        )
    }

    /// The shapes without the text, grown by `outset` on every side.
    static func fill(_ layout: Layout, outset: CGFloat = 0, color: CGColor, in context: CGContext) {
        let box = layout.labelBox.insetBy(dx: -outset, dy: -outset)
        let radius = box.height / 4
        context.setFillColor(color)
        context.fill(layout.bars.map { $0.insetBy(dx: -outset, dy: -outset) })
        context.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
    }
}
