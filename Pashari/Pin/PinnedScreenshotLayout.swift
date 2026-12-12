import CoreGraphics

/// Geometry in AppKit screen coordinates. The white border and the toolbar
/// keep their size as the picture zooms.
enum PinnedScreenshotLayout {
    static let border: CGFloat = 8
    static let toolbarHeight: CGFloat = 36
    static let minimumCardWidth: CGFloat = 180
    static let maximumToolbarWidth: CGFloat = 240
    private static let minimumPictureSide: CGFloat = 80
    private static let cascadeStep: CGFloat = 24

    struct Placement: Equatable {
        let frame: CGRect
        let imageSize: CGSize

        var imageBounds: CGRect {
            CGRect(
                x: (frame.width - imageSize.width) / 2,
                y: PinnedScreenshotLayout.toolbarHeight,
                width: imageSize.width,
                height: imageSize.height
            )
        }

        var imageFrame: CGRect {
            imageBounds.offsetBy(dx: frame.minX, dy: frame.minY)
        }

        var toolbarFrame: CGRect {
            let width = min(frame.width, maximumToolbarWidth)
            return CGRect(x: frame.midX - width / 2, y: frame.minY, width: width, height: toolbarHeight)
        }
    }

    static func initialPlacement(
        imageSize: CGSize,
        captureFrame: CGRect?,
        visibleFrame: CGRect,
        occupiedFrames: [CGRect] = [],
        cutoutTargets: [CGRect] = []
    ) -> Placement {
        let cutoutTargets = cutoutTargets.filter { $0.intersects(visibleFrame) }
        let scale = min(1, fittingScale(for: imageSize, in: visibleFrame))
        let size = scaledSize(imageSize, by: scale)
        let cardSize = cardSize(for: size)
        let location: CGPoint
        if let captureFrame, scale == 1, visibleFrame.contains(captureFrame) {
            // Align the picture itself with the capture, then fit the paper
            // edge if the selection was close to the edge of the screen.
            location = CGPoint(
                x: captureFrame.minX - (cardSize.width - size.width) / 2,
                y: captureFrame.maxY - size.height - toolbarHeight
            )
        } else {
            location = CGPoint(
                x: visibleFrame.midX - cardSize.width / 2,
                y: visibleFrame.midY - cardSize.height / 2
            )
        }

        func needsOffset(_ frame: CGRect) -> Bool {
            // AppKit can round the window's position when it is displayed.
            let tolerance: CGFloat = 1
            let roundedFrame = frame.insetBy(dx: -tolerance, dy: -tolerance)
            if cutoutTargets.contains(where: { roundedFrame.intersects($0) }) { return true }
            return occupiedFrames.contains { earlier in
                let sameOrigin = abs(earlier.minX - frame.minX) < tolerance
                    && abs(earlier.minY - frame.minY) < tolerance
                return sameOrigin || roundedFrame.contains(earlier)
            }
        }

        func availableFrame(startingAt frame: CGRect) -> CGRect? {
            guard needsOffset(frame) else { return frame }
            for step in occupiedFrames.indices {
                let offset = CGFloat(step + 1) * cascadeStep
                for direction: CGFloat in [1, -1] {
                    let shifted = confined(
                        frame.offsetBy(dx: offset * direction, dy: -offset * direction), to: visibleFrame
                    )
                    if !needsOffset(shifted) { return shifted }
                }
            }
            // A cutout's exposed edge can be transparent. Try the closest
            // position clear of both the draggable patch and the toolbar.
            guard !cutoutTargets.isEmpty else { return nil }
            let gap: CGFloat = 2
            let xs = [frame.minX] + cutoutTargets.flatMap { [$0.maxX + gap, $0.minX - frame.width - gap] }
            let ys = [frame.minY] + cutoutTargets.flatMap { [$0.maxY + gap, $0.minY - frame.height - gap] }
            var closest: CGRect?
            var distance = CGFloat.infinity
            for x in xs where x >= visibleFrame.minX && x + frame.width <= visibleFrame.maxX {
                for y in ys where y >= visibleFrame.minY && y + frame.height <= visibleFrame.maxY {
                    let shift = hypot(x - frame.minX, y - frame.minY)
                    guard shift < distance else { continue }
                    let candidate = CGRect(origin: CGPoint(x: x, y: y), size: frame.size)
                    if !needsOffset(candidate) {
                        closest = candidate
                        distance = shift
                    }
                }
            }
            return closest
        }

        let frame = confined(CGRect(origin: location, size: cardSize), to: visibleFrame)
        if let freeFrame = availableFrame(startingAt: frame) {
            return Placement(frame: freeFrame, imageSize: size)
        }

        // If moving the pin cannot uncover the ones underneath, try smaller
        // sizes with a wider margin around the new pin.
        var placement = Placement(frame: frame, imageSize: size)
        let maximumMargin = cutoutTargets.isEmpty
            ? CGFloat(occupiedFrames.count) * cascadeStep
            : min(visibleFrame.width, visibleFrame.height) / 2
        for margin in stride(from: cascadeStep, through: maximumMargin, by: cascadeStep) {
            let inset = visibleFrame.insetBy(dx: margin, dy: margin)
            guard inset.width >= minimumCardWidth, inset.height >= toolbarHeight + border + minimumPictureSide else {
                break
            }
            let reducedSize = scaledSize(imageSize, by: min(scale, fittingScale(for: imageSize, in: inset)))
            guard reducedSize != placement.imageSize else { continue }
            let reducedCard = Self.cardSize(for: reducedSize)
            let reducedFrame = CGRect(
                x: frame.midX - reducedCard.width / 2, y: frame.midY - reducedCard.height / 2,
                width: reducedCard.width, height: reducedCard.height
            )
            if let freeFrame = availableFrame(startingAt: reducedFrame) {
                return Placement(frame: freeFrame, imageSize: reducedSize)
            }
            placement = Placement(frame: reducedFrame, imageSize: reducedSize)
        }
        return placement
    }

    /// Keep the point beneath the pointer in place while the image zooms.
    /// On the paper margin, zoom around the picture's centre.
    static func zoomed(
        _ placement: Placement,
        originalSize: CGSize,
        to requestedScale: CGFloat,
        at anchor: CGPoint,
        in visibleFrame: CGRect
    ) -> Placement {
        let currentScale = placement.imageSize.width / originalSize.width
        let minimumScale = min(1, minimumPictureSide / max(originalSize.width, originalSize.height))
        // A zoom step and its inverse can land a rounding error away from 100%.
        let target = abs(requestedScale - 1) < 1e-9 ? 1 : requestedScale
        let scale = min(max(target, minimumScale), fittingScale(for: originalSize, in: visibleFrame))
        guard scale != currentScale else { return placement }
        let size = scaledSize(originalSize, by: scale)
        let cardSize = cardSize(for: size)
        let picture = placement.imageFrame
        let anchor = picture.contains(anchor) ? anchor : CGPoint(x: picture.midX, y: picture.midY)
        let ratio = scale / currentScale
        let origin = CGPoint(
            x: anchor.x - (anchor.x - picture.minX) * ratio - (cardSize.width - size.width) / 2,
            y: anchor.y - (anchor.y - picture.minY) * ratio - toolbarHeight
        )
        return Placement(
            frame: confined(CGRect(origin: origin, size: cardSize), to: visibleFrame),
            imageSize: size
        )
    }

    /// On a display change, move the pin into view and shrink it only if it
    /// no longer fits.
    static func relocated(_ placement: Placement, in visibleFrame: CGRect) -> Placement {
        let scale = min(1, fittingScale(for: placement.imageSize, in: visibleFrame))
        let size = scaledSize(placement.imageSize, by: scale)
        let frame = CGRect(
            x: placement.frame.minX,
            y: placement.frame.maxY - cardSize(for: size).height,
            width: cardSize(for: size).width,
            height: cardSize(for: size).height
        )
        return Placement(frame: confined(frame, to: visibleFrame), imageSize: size)
    }

    private static func fittingScale(for size: CGSize, in visibleFrame: CGRect) -> CGFloat {
        min(
            (visibleFrame.width - 2 * border) / size.width,
            (visibleFrame.height - border - toolbarHeight) / size.height
        )
    }

    private static func scaledSize(_ size: CGSize, by scale: CGFloat) -> CGSize {
        CGSize(width: size.width * scale, height: size.height * scale)
    }

    private static func cardSize(for size: CGSize) -> CGSize {
        CGSize(width: max(size.width + 2 * border, minimumCardWidth), height: size.height + border + toolbarHeight)
    }

    private static func confined(_ frame: CGRect, to visibleFrame: CGRect) -> CGRect {
        CGRect(
            x: max(visibleFrame.minX, min(frame.minX, visibleFrame.maxX - frame.width)),
            y: max(visibleFrame.minY, min(frame.minY, visibleFrame.maxY - frame.height)),
            width: frame.width,
            height: frame.height
        )
    }
}
