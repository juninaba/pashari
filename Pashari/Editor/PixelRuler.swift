import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The Measure tool. It shows one measurement at a time as a guide over the
/// picture; the document only changes when the user keeps the guide.
final class PixelRuler {
    typealias Axis = PixelBoundaries.Axis

    /// A stretch of whole pixels along one row or column of the image.
    struct Guide: Equatable {
        let axis: Axis
        /// The row of a horizontal guide, or the column of a vertical one.
        let line: Int
        /// The pixel it was started from. It counts until that side has been
        /// measured, and an arrow key's guide always contains it.
        let anchor: Int
        var isDragged = false
        var lower: Int?
        var upper: Int?

        var start: Int { lower ?? anchor }
        var end: Int { upper ?? anchor + 1 }
        var length: Int { end - start }

        /// Moves one end out to the next boundary.
        mutating func extend(up: Bool, to boundaries: [Int]) {
            if up {
                upper = boundaries.first { $0 > (upper ?? anchor) } ?? upper
            } else {
                lower = boundaries.last { $0 < (lower ?? anchor + 1) } ?? lower
            }
        }

        /// Moves one end back in, after it went a boundary too far.
        mutating func pullBack(up: Bool, to boundaries: [Int]) {
            if up {
                guard let upper, let previous = boundaries.last(where: { $0 < upper }), previous > (isDragged ? start : anchor) else { return }
                self.upper = previous
            } else {
                guard let lower, let next = boundaries.first(where: { $0 > lower }), next < (isDragged ? end : anchor + 1) else { return }
                self.lower = next
            }
        }
    }

    private let model: EditorModel
    var onChange: (() -> Void)?

    private(set) var guide: Guide? {
        didSet {
            if guide != oldValue { onChange?() }
        }
    }
    private var dragStart: CGPoint?
    /// Where the pointer was for the guide. The arrow keys go on with the
    /// guide until the pointer moves away from here.
    private var guidePointer = CGPoint.zero

    var isDragging: Bool { dragStart != nil }

    init(model: EditorModel) {
        self.model = model
    }

    func clear() {
        dragStart = nil
        guide = nil
    }

    private func keepGuide() {
        guard let dimension else { return }
        clear()
        model.add(.dimension(dimension))
    }

    // MARK: - Mouse

    /// `shown` is the part of the picture on screen. All points are image
    /// points. A drag may leave the picture; the measurement stops at its edge.
    func mouseDown(at point: CGPoint, zoom: CGFloat, shown: CGRect) {
        if isLabel(at: point, zoom: zoom, shown: shown) {
            keepGuide()
        } else {
            guide = nil
            dragStart = point
        }
    }

    /// Measures along the longer side of the drag, from pixel edge to pixel
    /// edge. The direction of the drag makes no difference.
    func mouseDragged(to point: CGPoint) {
        guard let dragStart else { return }
        let axis: Axis = abs(point.x - dragStart.x) >= abs(point.y - dragStart.y) ? .horizontal : .vertical
        let a = edge(nearest: dragStart, along: axis)
        let b = edge(nearest: point, along: axis)
        guidePointer = point
        guide = a == b ? nil : Guide(
            axis: axis,
            line: pixel(under: dragStart, along: axis == .horizontal ? .vertical : .horizontal),
            anchor: min(a, b), isDragged: true, lower: min(a, b), upper: max(a, b)
        )
    }

    func mouseUp(at point: CGPoint) {
        mouseDragged(to: point)
        dragStart = nil
    }

    // MARK: - Keyboard

    /// Returns whether the key was for the ruler. `pointer` is nil while it
    /// is not over the picture.
    func keyDown(with event: NSEvent, pointer: CGPoint?, zoom: CGFloat) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        let pullsBack = event.modifierFlags.contains(.shift)
        switch Int(event.keyCode) {
        case kVK_LeftArrow:
            return measure(.horizontal, up: false, pullsBack: pullsBack, pointer: pointer, zoom: zoom)
        case kVK_RightArrow:
            return measure(.horizontal, up: true, pullsBack: pullsBack, pointer: pointer, zoom: zoom)
        case kVK_UpArrow:
            return measure(.vertical, up: false, pullsBack: pullsBack, pointer: pointer, zoom: zoom)
        case kVK_DownArrow:
            return measure(.vertical, up: true, pullsBack: pullsBack, pointer: pointer, zoom: zoom)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            guard guide != nil else { return false }
            if !isDragging { keepGuide() }
            return true
        case kVK_Escape:
            guard guide != nil || isDragging else { return false }
            clear()
            return true
        default:
            return false
        }
    }

    private func measure(_ axis: Axis, up: Bool, pullsBack: Bool, pointer: CGPoint?, zoom: CGFloat) -> Bool {
        guard !isDragging else { return true }
        var next: Guide
        if let guide, guide.axis == axis, pullsBack || !hasLeft(guide, pointer: pointer, zoom: zoom) {
            next = guide
        } else {
            guard let pointer, !pullsBack else { return false }
            next = Guide(
                axis: axis,
                line: pixel(under: pointer, along: axis == .horizontal ? .vertical : .horizontal),
                anchor: pixel(under: pointer, along: axis)
            )
            guidePointer = pointer
        }
        // The marks on the picture are left out: a dimension kept in a gap
        // would be in the way of the next measurement there.
        let boundaries = PixelBoundaries.find(
            in: model.screenshot.image, along: axis, line: next.line, within: visiblePixels(along: axis)
        )
        if pullsBack {
            next.pullBack(up: up, to: boundaries)
        } else {
            next.extend(up: up, to: boundaries)
        }
        guide = next
        return true
    }

    /// Whether the pointer went on to something else. It moves a little when
    /// a finger leaves the trackpad, so a short move only counts when it
    /// crosses a boundary.
    private func hasLeft(_ guide: Guide, pointer: CGPoint?, zoom: CGFloat) -> Bool {
        guard let pointer else { return false }
        if hypot(pointer.x - guidePointer.x, pointer.y - guidePointer.y) * zoom > 4.001 { return true }

        let across: Axis = guide.axis == .horizontal ? .vertical : .horizontal
        let oldLine = pixel(under: guidePointer, along: across)
        // A drag ends on an edge, so there the pointer may be on either side.
        let dragEnd = guide.isDragged ? edge(nearest: guidePointer, along: guide.axis) : nil
        func crossesBoundary(along axis: Axis, line: Int) -> Bool {
            let a = pixel(under: guidePointer, along: axis)
            let b = pixel(under: pointer, along: axis)
            guard a != b else { return false }
            // The same boundaries as in `measure`. In only a few pixels, part
            // of an antialiased edge would look like a boundary of its own.
            return PixelBoundaries.find(
                in: model.screenshot.image, along: axis, line: line, within: visiblePixels(along: axis)
            ).contains {
                $0 > min(a, b) && $0 <= max(a, b) && (axis != guide.axis || line != oldLine || $0 != dragEnd)
            }
        }
        // Both ways round: next to a corner, only one of them may be free.
        return (crossesBoundary(along: across, line: pixel(under: guidePointer, along: guide.axis))
            || crossesBoundary(along: guide.axis, line: pixel(under: pointer, along: across)))
            && (crossesBoundary(along: guide.axis, line: oldLine)
                || crossesBoundary(along: across, line: pixel(under: pointer, along: guide.axis)))
    }

    // MARK: - Pixels

    private func visiblePixels(along axis: Axis) -> Range<Int> {
        let rect = model.visibleRect
        let scale = model.screenshot.scale
        let (lower, upper) = axis == .horizontal ? (rect.minX, rect.maxX) : (rect.minY, rect.maxY)
        return Int((lower * scale).rounded())..<Int((upper * scale).rounded())
    }

    private func pixel(under point: CGPoint, along axis: Axis) -> Int {
        let range = visiblePixels(along: axis)
        return max(min(Int(position(of: point, along: axis).rounded(.down)), range.upperBound - 1), range.lowerBound)
    }

    private func edge(nearest point: CGPoint, along axis: Axis) -> Int {
        let range = visiblePixels(along: axis)
        return max(min(Int(position(of: point, along: axis).rounded()), range.upperBound), range.lowerBound)
    }

    /// In pixels. At zooms such as 120%, a pointer right on an edge comes out
    /// a tiny bit before it, which must not round to the pixel before.
    private func position(of point: CGPoint, along axis: Axis) -> CGFloat {
        (axis == .horizontal ? point.x : point.y) * model.screenshot.scale + 1e-6
    }

    private var dimension: PixelDimension? {
        guard let guide else { return nil }
        let scale = model.screenshot.scale
        // Along the middle of the measured row or column of pixels.
        let across = (CGFloat(guide.line) + 0.5) / scale
        let start = CGFloat(guide.start) / scale
        let end = CGFloat(guide.end) / scale
        return PixelDimension(
            from: guide.axis == .horizontal ? CGPoint(x: start, y: across) : CGPoint(x: across, y: start),
            to: guide.axis == .horizontal ? CGPoint(x: end, y: across) : CGPoint(x: across, y: end),
            scale: scale,
            frame: model.visibleRect
        )
    }

    // MARK: - Showing the guide

    private static let guideStyle = PixelDimension.Style(thickness: 2, fontSize: 12)

    /// The guide keeps its size on screen, so it is laid out in screen
    /// points: image points times the zoom.
    private func guideLayout(zoom: CGFloat, shown: CGRect) -> (layout: PixelDimension.Layout, label: String)? {
        guard let dimension else { return nil }
        let toScreen = CGAffineTransform(scaleX: zoom, y: zoom)
        // Return keeps it, as does a click on the label.
        let label = dimension.label + " ↩"
        let layout = PixelDimension.layout(
            from: dimension.from.applying(toScreen),
            to: dimension.to.applying(toScreen),
            label: label,
            style: Self.guideStyle,
            within: shown.applying(toScreen)
        )
        // Scrolled away: the label alone would point at nothing.
        guard layout.bars.contains(where: { $0.intersects(shown.applying(toScreen)) }) else { return nil }
        return (layout, label)
    }

    func isLabel(at point: CGPoint, zoom: CGFloat, shown: CGRect) -> Bool {
        guard !isDragging, let guide = guideLayout(zoom: zoom, shown: shown) else { return false }
        return guide.layout.labelBox.contains(point.applying(CGAffineTransform(scaleX: zoom, y: zoom)))
    }

    /// The context must use image points, as for `AnnotationRenderer`.
    func drawGuide(zoom: CGFloat, shown: CGRect, in context: CGContext) {
        guard let guide = guideLayout(zoom: zoom, shown: shown) else { return }
        context.saveGState()
        context.scaleBy(x: 1 / zoom, y: 1 / zoom)
        // White around the accent colour shows on any background.
        PixelDimension.fill(guide.layout, outset: 1, color: NSColor.white.cgColor, in: context)
        PixelDimension.draw(
            guide.layout, label: guide.label, color: NSColor(EditorStyle.accent).cgColor, textColor: .white, in: context
        )
        context.restoreGState()
    }
}
