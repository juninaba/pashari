import CoreGraphics

enum ThumbnailLayout {
    static let maximumPreviewSize = CGSize(width: 240, height: 160)
    static let minimumPreviewSize = CGSize(width: 148, height: 48)

    static let paperBorder: CGFloat = 8
    static let toolbarHeight: CGFloat = 36
    static let margin: CGFloat = 16
    static let spacing: CGFloat = 12
    static let maximumCount = 24

    static func previewSize(for imageSize: CGSize) -> CGSize {
        fittedSize(for: previewedPart(of: imageSize)?.size ?? imageSize)
    }

    static func previewedPart(of imageSize: CGSize) -> CGRect? {
        guard imageSize.width > 0, imageSize.height > 0 else { return nil }
        let whole = fittedSize(for: imageSize)
        let fittedWidth = imageSize.width * whole.height / imageSize.height
        guard fittedWidth < whole.width / 2 else { return nil }
        let factor = min(maximumPreviewSize.width / imageSize.width, 1)
        let height = maximumPreviewSize.height / factor
        return CGRect(x: 0, y: 0, width: imageSize.width, height: min(height, imageSize.height))
    }

    static func showsOnlyTheTop(of imageSize: CGSize) -> Bool {
        guard let part = previewedPart(of: imageSize) else { return false }
        return part.height < imageSize.height
    }

    private static func fittedSize(for imageSize: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0 else { return minimumPreviewSize }
        let factor = min(
            maximumPreviewSize.width / imageSize.width,
            maximumPreviewSize.height / imageSize.height,
            1
        )
        return CGSize(
            width: max((imageSize.width * factor).rounded(), minimumPreviewSize.width),
            height: max((imageSize.height * factor).rounded(), minimumPreviewSize.height)
        )
    }

    static func cardSize(for imageSize: CGSize) -> CGSize {
        let preview = previewSize(for: imageSize)
        return CGSize(
            width: preview.width + paperBorder * 2,
            height: preview.height + paperBorder + toolbarHeight
        )
    }

    static func previewFrame(inCardOf cardSize: CGSize) -> CGRect {
        CGRect(
            x: paperBorder,
            y: toolbarHeight,
            width: cardSize.width - paperBorder * 2,
            height: cardSize.height - paperBorder - toolbarHeight
        )
    }

    static func fittingCount(for cardSizes: [CGSize], in area: CGRect) -> Int {
        guard let tallest = cardSizes.map(\.height).max() else { return 0 }
        let older = ThumbnailSpread.capacity(aboveCardOfHeight: tallest, in: area)
        return min(1 + older, cardSizes.count, maximumCount)
    }

    struct Placement: Equatable {
        var frame: CGRect
        var angle: CGFloat = 0
        var scale: CGFloat = 1
        var isHidden = false

        var scaledFrame: CGRect {
            frame.insetBy(dx: frame.width * (1 - scale) / 2, dy: frame.height * (1 - scale) / 2)
        }
    }

    private static let pileSlots: [(rise: CGFloat, shift: CGFloat, degrees: CGFloat)] = [
        (rise: 10, shift: -2, degrees: -4),
        (rise: 8, shift: 6, degrees: 5),
        (rise: 6, shift: 1, degrees: -2),
        (rise: 4, shift: 4, degrees: 3),
    ]

    static func frontFrame(for cardSize: CGSize, in area: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: area.minX + margin, y: area.minY + margin), size: cardSize)
    }

    static func pilePlacements(for cardSizes: [CGSize], in area: CGRect) -> [Placement] {
        guard let first = cardSizes.first else { return [] }
        let front = frontFrame(for: first, in: area)
        var pileTop = front.maxY
        return cardSizes.enumerated().map { index, size in
            guard index > 0 else { return Placement(frame: front) }
            let isHidden = index > pileSlots.count
            let slot = pileSlots[min(index, pileSlots.count) - 1]
            let bottom = max(front.minY, pileTop + (isHidden ? 0 : slot.rise) - size.height)
            if !isHidden {
                pileTop = bottom + size.height
            }
            return Placement(
                frame: CGRect(x: front.minX + slot.shift, y: bottom, width: size.width, height: size.height),
                angle: slot.degrees * .pi / 180,
                isHidden: isHidden
            )
        }
    }
}
