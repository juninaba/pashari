import AppKit

/// The zoom keys and ⌘-scrolling. Pinching is the scroll view's own.
final class EditorZoom {
    private static let step: CGFloat = 1.25

    private let scrollView: NSScrollView
    private var isScrollingToZoom = false

    init(scrollView: NSScrollView) {
        self.scrollView = scrollView
    }

    /// Returns nil when the key is not for zooming.
    static func action(for event: NSEvent) -> Action? {
        guard event.type == .keyDown, event.modifierFlags.contains(.command),
              event.modifierFlags.isDisjoint(with: [.control, .option])
        else { return nil }
        // + needs Shift on both US and Japanese keyboards, where it is on
        // different keys. The same key counts without Shift too.
        if KeyLetter.types("+", event) { return .zoomIn }
        if KeyLetter.types("-", event) { return .zoomOut }
        if KeyLetter.types("0", event) { return .fit }
        return nil
    }

    enum Action {
        case zoomIn, zoomOut, fit
    }

    func zoomIn() { step(by: Self.step) }
    func zoomOut() { step(by: 1 / Self.step) }

    private func step(by factor: CGFloat) {
        let old = scrollView.magnification
        var new = old * factor
        // Stops at 100% on the way, where the picture is sharpest.
        if (old < 1 && new > 1) || (old > 1 && new < 1) { new = 1 }
        let shown = scrollView.contentView.bounds
        zoom(to: new, around: CGPoint(x: shown.midX, y: shown.midY))
    }

    /// Returns whether the event was used up. A gesture zooms or scrolls as
    /// a whole, also when ⌘ is pressed or let go while it is still rolling.
    func scroll(with event: NSEvent) -> Bool {
        let isWheel = event.phase.isEmpty && event.momentumPhase.isEmpty
        if isWheel || !event.phase.isDisjoint(with: [.mayBegin, .began]) {
            isScrollingToZoom = event.modifierFlags.contains(.command)
                && scrollView.bounds.contains(scrollView.convert(event.locationInWindow, from: nil))
        }
        guard isScrollingToZoom else { return false }
        if event.momentumPhase.isEmpty, event.scrollingDeltaY != 0 {
            // As for pinned screenshots.
            let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.008 : 0.1)
            zoom(
                to: scrollView.magnification * exp(delta),
                around: scrollView.contentView.convert(event.locationInWindow, from: nil)
            )
        }
        return true
    }

    private func zoom(to magnification: CGFloat, around point: CGPoint) {
        scrollView.setMagnification(
            min(max(magnification, scrollView.minMagnification), scrollView.maxMagnification), centeredAt: point
        )
    }
}
