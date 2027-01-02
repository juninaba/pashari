import CoreGraphics

enum ScrollOverviewPlacement {
    static let width: CGFloat = 100
    static let minimumWidth: CGFloat = 60
    static let preferredHeight: CGFloat = 360
    static let minimumHeight: CGFloat = 200
    private static let gap = ControlBarPlacement.gap

    static func frame(nextTo area: CGRect, avoiding bar: CGRect, in visibleFrame: CGRect) -> CGRect? {
        let room = visibleFrame.insetBy(dx: gap, dy: gap)
        let right = min(width, room.maxX - area.maxX - gap).rounded(.down)
        let left = min(width, area.minX - gap - room.minX).rounded(.down)
        let columns = [
            (x: (area.maxX + gap).rounded(.up), width: right),
            (x: (area.minX - gap - left).rounded(.down), width: left),
        ]
        let widestFirst = left > right ? [columns[1], columns[0]] : columns
        for column in widestFirst where column.width >= minimumWidth {
            if let rows = rows(in: column.x...column.x + column.width, nextTo: area, avoiding: bar, in: room) {
                return CGRect(
                    x: column.x,
                    y: rows.lowerBound,
                    width: column.width,
                    height: rows.upperBound - rows.lowerBound
                )
            }
        }
        return nil
    }

    private static func rows(
        in column: ClosedRange<CGFloat>,
        nextTo area: CGRect,
        avoiding bar: CGRect,
        in room: CGRect
    ) -> ClosedRange<CGFloat>? {
        var (bottom, top) = (room.minY, room.maxY)
        if bar.minX - gap < column.upperBound, bar.maxX + gap > column.lowerBound {
            func sharedHeight(_ bottom: CGFloat, _ top: CGFloat) -> CGFloat {
                min(top, area.maxY) - max(bottom, area.minY)
            }
            if sharedHeight(bar.maxY + gap, top) >= sharedHeight(bottom, bar.minY - gap) {
                bottom = max(bottom, bar.maxY + gap)
            } else {
                top = min(top, bar.minY - gap)
            }
        }
        bottom.round(.up)
        top.round(.down)
        let height = min(max(area.height, preferredHeight).rounded(), top - bottom)
        guard height >= minimumHeight else { return nil }
        let upper = min(max(area.maxY.rounded(), bottom + height), top)
        return upper - height...upper
    }
}
