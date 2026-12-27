import CoreGraphics
import Foundation

enum EditorTool: String, CaseIterable, Identifiable {
    case select
    case arrow, rectangle, ellipse, line, pen, text, counter, blur, redact, crop
    case eyedropper

    var id: Self { self }

    var symbolName: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "oval"
        case .line: "line.diagonal"
        case .pen: "scribble"
        case .text: "textformat"
        case .counter: "1.circle"
        case .blur: "drop"
        case .redact: "rectangle.fill"
        case .crop: "crop"
        case .eyedropper: "eyedropper"
        }
    }

    var label: String {
        switch self {
        case .select: String(localized: "Select")
        case .arrow: String(localized: "Arrow")
        case .rectangle: String(localized: "Rectangle")
        case .ellipse: String(localized: "Ellipse")
        case .line: String(localized: "Line")
        case .pen: String(localized: "Pen")
        case .text: String(localized: "Text")
        case .counter: String(localized: "Number")
        case .blur: String(localized: "Blur")
        case .redact: String(localized: "Redact") + " / " + String(localized: "Smart Redaction")
        case .crop: String(localized: "Crop")
        case .eyedropper: String(localized: "Pick Color")
        }
    }

    /// The key that chooses this tool, without any modifier.
    var key: Character {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .rectangle: "r"
        case .ellipse: "o"
        case .line: "l"
        case .pen: "p"
        case .text: "t"
        case .counter: "n"
        case .blur: "b"
        // R is the rectangle's. X crosses something out.
        case .redact: "x"
        case .crop: "c"
        case .eyedropper: "i"
        }
    }

    init?(key: Character) {
        guard let tool = Self.allCases.first(where: { $0.key == key }) else { return nil }
        self = tool
    }

    /// The tooltip.
    var help: String { "\(label) (\(key.uppercased()))" }

    /// The shape this tool makes from a drag between two points, or nil for
    /// tools that do not work by dragging out a shape (select, pen, text,
    /// number, crop and the eyedropper are handled separately).
    func shape(from start: CGPoint, to end: CGPoint) -> Annotation.Shape? {
        let rect = CGRect(corner: start, oppositeCorner: end)
        switch self {
        case .arrow: return .arrow(from: start, to: end)
        case .line: return .line(from: start, to: end)
        case .rectangle: return .rectangle(rect)
        case .ellipse: return .ellipse(rect)
        case .blur: return .blur(rect)
        case .redact: return .redaction(rect)
        case .select, .pen, .text, .counter, .crop, .eyedropper: return nil
        }
    }

    /// Where a drag from `start` ends while Shift is held: arrows and lines
    /// snap to the nearest 45 degrees, rectangles and ellipses become
    /// squares and circles. Other tools are left alone. The result never
    /// leaves `bounds`.
    func constrainedEnd(from start: CGPoint, to end: CGPoint, within bounds: CGRect) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y

        switch self {
        case .arrow, .line:
            guard dx != 0 || dy != 0 else { return end }
            // The eight allowed directions, as unit vectors. Picking from a
            // table keeps "horizontal" exactly horizontal, with no rounding
            // error creeping into the other axis.
            let diagonal = CGFloat(0.5).squareRoot()
            let directions: [CGPoint] = [
                CGPoint(x: 1, y: 0), CGPoint(x: diagonal, y: diagonal),
                CGPoint(x: 0, y: 1), CGPoint(x: -diagonal, y: diagonal),
                CGPoint(x: -1, y: 0), CGPoint(x: -diagonal, y: -diagonal),
                CGPoint(x: 0, y: -1), CGPoint(x: diagonal, y: -diagonal),
            ]
            let step = Int((atan2(dy, dx) / (.pi / 4)).rounded())
            let direction = directions[((step % 8) + 8) % 8]

            // How far the pointer has gone along that direction, cut short
            // where the line would leave the image.
            var length = dx * direction.x + dy * direction.y
            if direction.x > 0 { length = min(length, (bounds.maxX - start.x) / direction.x) }
            if direction.x < 0 { length = min(length, (bounds.minX - start.x) / direction.x) }
            if direction.y > 0 { length = min(length, (bounds.maxY - start.y) / direction.y) }
            if direction.y < 0 { length = min(length, (bounds.minY - start.y) / direction.y) }
            length = max(length, 0)
            return CGPoint(x: start.x + direction.x * length, y: start.y + direction.y * length)

        case .rectangle, .ellipse:
            let roomX = dx < 0 ? start.x - bounds.minX : bounds.maxX - start.x
            let roomY = dy < 0 ? start.y - bounds.minY : bounds.maxY - start.y
            let side = max(min(max(abs(dx), abs(dy)), roomX, roomY), 0)
            return CGPoint(
                x: start.x + (dx < 0 ? -side : side),
                y: start.y + (dy < 0 ? -side : side)
            )

        case .select, .pen, .text, .counter, .blur, .redact, .crop, .eyedropper:
            return end
        }
    }
}
