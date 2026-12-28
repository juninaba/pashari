import AppKit

extension NSWindow {
    func center(on screen: NSScreen) {
        setFrameOrigin(Self.originCentering(frame.size, in: screen.visibleFrame))
    }

    static func originCentering(_ size: CGSize, in area: CGRect) -> CGPoint {
        CGPoint(
            x: (area.midX - size.width / 2).rounded(),
            y: min(area.midY - size.height / 2, area.maxY - size.height).rounded()
        )
    }
}
