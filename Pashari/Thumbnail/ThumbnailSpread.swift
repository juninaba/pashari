import CoreGraphics

struct ThumbnailSpread {
    struct Focus: Equatable {
        var position: CGFloat
        var level: CGFloat
        var index: Int
        fileprivate var ceiling: CGFloat

        fileprivate var offset: CGFloat { position + 0.5 - CGFloat(index) }

        func moved(to index: Int) -> Focus {
            Focus(position: position + CGFloat(index - self.index), level: level, index: index, ceiling: ceiling)
        }
    }

    private static let restingScale: CGFloat = 0.34
    private static let largestScale: CGFloat = 0.86
    private static let reach: CGFloat = 2.6
    private static let strips: ClosedRange<CGFloat> = 16...58
    static let slack: CGFloat = 6

    let front: CGRect
    private let sizes: [CGSize]
    private let area: CGRect
    private let strip: CGFloat

    init?(cardSizes: [CGSize], in area: CGRect) {
        guard let first = cardSizes.first else { return nil }
        sizes = cardSizes
        self.area = area
        front = ThumbnailLayout.frontFrame(for: first, in: area)
        strip = Self.strip(for: cardSizes.count - 1, in: Self.room(aboveCardOfHeight: first.height, in: area))
    }

    private static let fullSize = ThumbnailLayout.cardSize(for: ThumbnailLayout.maximumPreviewSize)
    private static let tileSize = CGSize(width: fullSize.width * restingScale, height: fullSize.height * restingScale)
    private static let outLift = (fullSize.height - ThumbnailLayout.toolbarHeight) / 2
    private static let outHeight = fullSize.height - ThumbnailLayout.toolbarHeight / 2

    private static func room(aboveCardOfHeight height: CGFloat, in area: CGRect) -> CGFloat {
        area.height - ThumbnailLayout.margin * 2 - height - ThumbnailLayout.spacing
    }

    private static func strip(for count: Int, in room: CGFloat) -> CGFloat {
        let count = CGFloat(count)
        let forOut = (room - tileSize.height / 2 - outHeight) / max(count - 0.5, 1)
        let forOthers = (room - outHeight - tileSize.height) / max(count - 2.5, 1)
        return min(max(min(forOut, forOthers), 1), strips.upperBound)
    }

    static func capacity(aboveCardOfHeight height: CGFloat, in area: CGRect) -> Int {
        let room = room(aboveCardOfHeight: height, in: area)
        guard room >= fullSize.height else { return 0 }
        return (1...ThumbnailLayout.maximumCount).last { strip(for: $0, in: room) >= strips.lowerBound } ?? 1
    }

    private var olderCount: Int { sizes.count - 1 }
    private var bottom: CGFloat { front.maxY + ThumbnailLayout.spacing }

    private func restingLevel(at position: CGFloat) -> CGFloat {
        bottom + Self.tileSize.height / 2 + position * strip
    }

    private var top: CGFloat { restingLevel(at: CGFloat(olderCount) - 0.5) }

    private func isInColumn(_ point: CGPoint, upTo top: CGFloat) -> Bool {
        olderCount > 0
            && point.x >= area.minX && point.x <= front.minX + Self.fullSize.width + Self.slack
            && point.y >= front.maxY - Self.slack && point.y <= top
    }

    func bounds(from focus: Focus?) -> CGRect {
        guard olderCount > 0 else { return front }
        let highest = min(max(top, focus?.ceiling ?? top) + Self.outHeight + Self.tileSize.height, area.maxY - ThumbnailLayout.margin)
        return front.union(CGRect(
            x: front.minX,
            y: front.minY,
            width: Self.fullSize.width,
            height: max(highest - front.minY, 0)
        ))
    }

    var bounds: CGRect { bounds(from: nil) }

    func placement(at index: Int, focus: Focus?) -> ThumbnailLayout.Placement {
        guard index > 0 else { return .init(frame: front) }
        if let focus, focus.index == index {
            return .init(frame: outFrame(at: index, focus: focus))
        }
        let size = sizes[index]
        let resting = min(Self.tileSize.width / size.width, Self.tileSize.height / size.height, 1)
        var scale = resting
        var level = restingLevel(at: CGFloat(index - 1)) + (Self.tileSize.height - size.height * resting) / 2
        if let focus {
            let distance = CGFloat(index) - 0.5 - focus.position
            let swelling = pow(Self.swelling(at: distance), 1.5)
            func swollen(_ resting: CGFloat) -> CGFloat {
                max(resting, min(resting + (1 - resting) * swelling, Self.largestScale))
            }
            scale = swollen(resting)
            let spare = (Self.fullSize.height * swollen(Self.restingScale) - size.height * scale) / 2
            let side = distance > 0 ? 1 : 1 - 2 * min(Self.nearness(at: distance) * 1.6, 1)
            level = focus.level + distance * strip + shift(at: distance) + spare * side
        }
        let shown = CGSize(width: size.width * scale, height: size.height * scale)
        level = min(level, area.maxY - ThumbnailLayout.margin - shown.height / 2)
        return .init(
            frame: CGRect(
                x: front.minX + shown.width / 2 - size.width / 2,
                y: level - size.height / 2,
                width: size.width,
                height: size.height
            ),
            scale: scale
        )
    }

    private static func swelling(at distance: CGFloat) -> CGFloat {
        let distance = abs(distance)
        guard distance < reach else { return 0 }
        return (1 + cos(.pi * distance / reach)) / 2
    }

    private func shift(at distance: CGFloat) -> CGFloat {
        let up = Self.outHeight + Self.tileSize.height / 4 - strip * 2
        let down = max(0, (60 - strip) * 1.2)
        let near = Self.nearness(at: distance)
        return Self.outLift * near + (distance > 0 ? up : -down) * (1 - near)
    }

    private static func nearness(at distance: CGFloat) -> CGFloat {
        (1 + cos(.pi * min(abs(distance) / 2.2, 1))) / 2
    }

    func outFrame(at index: Int, focus: Focus) -> CGRect {
        let size = sizes[index]
        let y = focus.level - ThumbnailLayout.toolbarHeight / 2 - focus.offset * 16
        let highest = area.maxY - ThumbnailLayout.margin - size.height
        return CGRect(
            x: front.minX,
            y: min(y, highest),
            width: size.width,
            height: size.height
        )
    }

    func focus(on index: Int) -> Focus {
        let position = CGFloat(index - 1)
        return Focus(position: position + 0.5, level: restingLevel(at: position), index: index, ceiling: top)
    }

    func focus(at point: CGPoint, from previous: CGPoint? = nil, current: Focus? = nil) -> Focus? {
        guard olderCount > 0 else { return nil }
        let highest = max(top, current?.ceiling ?? top)
        let level = min(point.y, highest)
        let base = restingLevel(at: -0.5)
        let last = CGFloat(olderCount)

        var position: CGFloat
        if let current {
            position = current.position
            let floor = front.maxY - Self.slack
            let summit = highest + base - floor
            let from = current.level < highest ? current.level : max(previous?.y ?? highest, highest)
            if level < current.level {
                let left = max(level - floor, 0) / max(current.level - floor, 1)
                position = min(position - (max(current.level, base) - max(level, base)) / strip, position * left)
            } else if point.y > from {
                let from = max(from, base)
                let to = max(point.y, base)
                let left = max(summit - to, 0) / max(summit - from, 1)
                position = max(position + (to - from) / strip, last - (last - position) * left)
            }
            position = current.position
                + (position - current.position) * Self.steepness(from: previous ?? point, to: point)
        } else {
            position = (level - base) / strip
        }
        position = min(max(position, 0), last)

        var index = min(Int(position), olderCount - 1) + 1
        if let current, current.index <= olderCount {
            let slack = max(0.1, 3 / strip)
            if position > CGFloat(current.index - 1) - slack, position < CGFloat(current.index) + slack {
                index = current.index
            }
        }
        let focus = Focus(position: position, level: level, index: index, ceiling: highest)
        guard
            isInColumn(point, upTo: highest) || point.y > highest && isOnCard(point, focus: focus)
        else { return nil }
        return focus
    }

    func isOnCard(_ point: CGPoint, focus: Focus) -> Bool {
        var card = outFrame(at: focus.index, focus: focus).insetBy(dx: -Self.slack, dy: -Self.slack)
        card.size.width = card.maxX - area.minX
        card.origin.x = area.minX
        return card.contains(point)
    }

    func contains(_ point: CGPoint, focus: Focus?) -> Bool {
        let corner = CGRect(x: area.minX, y: area.minY, width: front.maxX - area.minX, height: front.maxY - area.minY)
        return corner.insetBy(dx: -Self.slack, dy: -Self.slack).contains(point)
            || isInColumn(point, upTo: max(top, focus?.ceiling ?? top))
            || focus.map { isOnCard(point, focus: $0) } == true
    }

    private static func steepness(from start: CGPoint, to end: CGPoint) -> CGFloat {
        let across = abs(end.x - start.x)
        guard across > 0 else { return 1 }
        return min(max((abs(end.y - start.y) / across - 0.35) / 0.45, 0), 1)
    }

    static func isSideways(from start: CGPoint, to end: CGPoint) -> Bool {
        let across = abs(end.x - start.x)
        return across > 0 && abs(end.y - start.y) * 1.5 <= across
    }
}
