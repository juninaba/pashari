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

        static func font(ofSize size: CGFloat) -> NSFont {
            .monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        }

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
        /// Smaller than the style's where the picture has no room for it.
        var fontSize: CGFloat

        var bounds: CGRect { bars.reduce(labelBox) { $0.union($1) } }
    }

    func layout(size: StrokeSize) -> Layout {
        // On whole pixels the ends stay sharp.
        var style = Style(size: size)
        style.thickness = (style.thickness * scale).rounded() / scale
        var layout = Self.layout(from: from, to: to, label: label, style: style, within: frame)
        // A moved mark may start between pixels. Moving the start first keeps
        // the length: rounded on their own, the ends could go apart.
        let start = isHorizontal ? from.x : from.y
        let shift = (start * scale).rounded() / scale - start
        layout.bars = layout.bars.map {
            $0.offsetBy(dx: isHorizontal ? shift : 0, dy: isHorizontal ? 0 : shift).snappedToPixels(scale: scale)
        }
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

        // The label goes above a horizontal line or right of a vertical one,
        // on the other side at the edge of the picture, and gets smaller
        // where neither has room. Only a tiny label may cover the line.
        let middle = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        // Clamping can leave the box out by a rounding error.
        let room = frame.insetBy(dx: -0.01, dy: -0.01)
        var fontSize = style.fontSize
        while true {
            let text = (label as NSString).size(withAttributes: [.font: Style.font(ofSize: fontSize)])
            let size = CGSize(width: text.width + fontSize * 0.9, height: text.height + fontSize * 0.24)
            let distance = reach + fontSize * 0.25 + (isHorizontal ? size.height : size.width) / 2
            var offsets = isHorizontal ? [-distance, distance] : [distance, -distance]
            if fontSize < 6 { offsets.append(0) }
            for offset in offsets {
                var box = CGRect(
                    x: middle.x - size.width / 2, y: middle.y - size.height / 2,
                    width: size.width, height: size.height
                )
                // Along the line it may slide into the picture. On the line
                // it may slide both ways.
                if isHorizontal || offset == 0 {
                    box.origin.x = max(min(box.origin.x, frame.maxX - size.width), frame.minX)
                } else {
                    box.origin.x += offset
                }
                if !isHorizontal || offset == 0 {
                    box.origin.y = max(min(box.origin.y, frame.maxY - size.height), frame.minY)
                } else {
                    box.origin.y += offset
                }
                if room.contains(box) || fontSize < 1 {
                    return Layout(bars: bars, labelBox: box, fontSize: fontSize)
                }
            }
            fontSize *= 0.9
        }
    }

    // MARK: - Drawing

    func draw(color: AnnotationColor, size: StrokeSize, in context: CGContext) {
        Self.draw(
            layout(size: size), label: label,
            color: color.cgColor, textColor: color.prefersDarkText ? .black : .white, in: context
        )
    }

    static func draw(
        _ layout: Layout, label: String, color: CGColor, textColor: NSColor, in context: CGContext
    ) {
        fill(layout, color: color, in: context)
        // The same padding as in `layout`.
        let origin = CGPoint(
            x: layout.labelBox.minX + layout.fontSize * 0.45, y: layout.labelBox.minY + layout.fontSize * 0.12
        )
        let font = Style.font(ofSize: layout.fontSize)
        AnnotationRenderer.drawText(
            label, at: origin, attributes: [.font: font, .foregroundColor: textColor], in: context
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
