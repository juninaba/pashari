import CoreGraphics

/// A dot on or beside the mark just drawn, to correct it by while its tool
/// is still chosen. (The select tool has `Annotation.Handle` instead.)
///
/// A drag with a drawing tool is almost always the next mark, and that one
/// often starts on or next to the last: a line goes on from where the last
/// one ended, several arrows share a start, black boxes follow the lines of
/// a text. So only these dots pick a mark up. They leave the likely starting
/// points alone: the ends, the corners, and the whole outline.
enum MarkGrip: Equatable {
    case move
    case resize(Annotation.Handle)
}

extension Annotation {
    /// From the end of a mark to the dot that moves that end, on screen.
    static let gripDistance: CGFloat = 18
    static let gripDiameter: CGFloat = 11
    /// Out to the edge of the ring around a dot and no further, so that a
    /// press beside a dot draws.
    static let gripHitRadius = (gripDiameter + handleLineWidth) / 2
    /// A shorter mark has no dot in its middle, on screen. It would leave no
    /// room to draw from the mark itself.
    static let minimumLengthForMoveGrip: CGFloat = 40

    /// The dots of this mark, in image points. A dot outside `visible` is
    /// left out: it could be neither seen nor reached.
    ///
    /// Only the two ends a box is dragged out between get a dot. The next
    /// box in a list or a row starts near one of the other two corners.
    ///
    /// Pen strokes have none, because the strokes of a letter cross anywhere.
    /// Text and numbers are picked up directly, see `isInside(_:)`.
    func grips(magnification: CGFloat = 1, within visible: CGRect) -> [(grip: MarkGrip, point: CGPoint)] {
        let scale = max(magnification, 0.01)
        let first: (handle: Handle, point: CGPoint)
        let last: (handle: Handle, point: CGPoint)
        /// Points away from the mark at `last`, with a length of 1.
        let outward: CGPoint
        switch shape {
        case .arrow(let from, let to), .line(let from, let to):
            let length = hypot(to.x - from.x, to.y - from.y)
            guard length > 0 else { return [] }
            first = (.start, from)
            last = (.end, to)
            outward = CGPoint(x: (to.x - from.x) / length, y: (to.y - from.y) / length)
        case .rectangle(let rect), .ellipse(let rect), .blur(let rect), .redaction(let rect):
            first = (.topLeft, CGPoint(x: rect.minX, y: rect.minY))
            last = (.bottomRight, CGPoint(x: rect.maxX, y: rect.maxY))
            let diagonal = CGFloat(0.5).squareRoot()
            outward = CGPoint(x: diagonal, y: diagonal)
        case .pen, .text, .counter:
            return []
        }

        let distance = Self.gripDistance / scale

        var grips: [(MarkGrip, CGPoint)] = [
            (.resize(first.handle), CGPoint(
                x: first.point.x - outward.x * distance, y: first.point.y - outward.y * distance
            )),
            (.resize(last.handle), CGPoint(
                x: last.point.x + outward.x * distance, y: last.point.y + outward.y * distance
            )),
        ]
        if hypot(last.point.x - first.point.x, last.point.y - first.point.y) * scale >= Self.minimumLengthForMoveGrip {
            grips.append((.move, CGPoint(
                x: (first.point.x + last.point.x) / 2, y: (first.point.y + last.point.y) / 2
            )))
        }
        return grips.filter { visible.contains($0.1) }
    }

    func grip(at point: CGPoint, magnification: CGFloat = 1, within visible: CGRect) -> MarkGrip? {
        let radius = Self.gripHitRadius / max(magnification, 0.01)
        return grips(magnification: magnification, within: visible)
            .first { hypot(point.x - $0.point.x, point.y - $0.point.y) <= radius }?
            .grip
    }

    /// Whether `point` is on a text or a number itself, with no margin: the
    /// next one may well go right beside it.
    func isInside(_ point: CGPoint) -> Bool {
        switch shape {
        case .text:
            return bounds.contains(point)
        case .counter(_, let center):
            return hypot(point.x - center.x, point.y - center.y) <= size.counterRadius
        case .arrow, .line, .rectangle, .ellipse, .pen, .blur, .redaction:
            return false
        }
    }
}
