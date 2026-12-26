import AppKit
import QuartzCore

/// The arrow from the card into the list. It lies over System Settings, so
/// clicks and drops go through it.
final class PermissionGuideArrowPanel: NSPanel {
    private let line = CAShapeLayer()

    init() {
        super.init(
            contentRect: CGRect(origin: .zero, size: PermissionGuideLayout.arrowSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = ThumbnailPanel.windowLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none

        line.frame = CGRect(origin: .zero, size: PermissionGuideLayout.arrowSize)
        line.path = Self.path
        line.fillColor = nil
        line.strokeColor = ThumbnailStyle.badge
        line.lineWidth = 4
        line.lineCap = .round
        line.lineJoin = .round
        let view = NSView(frame: line.frame)
        view.wantsLayer = true
        view.layer?.addSublayer(line)
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(in frame: CGRect) {
        if self.frame != frame {
            setFrame(frame, display: true)
        }
        guard !isVisible else { return }
        orderFrontRegardless()
        if !ThumbnailMotion.isReduced {
            let drawing = CABasicAnimation(keyPath: "strokeEnd")
            drawing.fromValue = 0
            drawing.toValue = 1
            drawing.duration = 0.7
            drawing.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            line.add(drawing, forKey: "drawing")
        }
    }

    /// One loop on the way down, then the head.
    private static let path: CGPath = {
        let path = CGMutablePath()
        let top = PermissionGuideLayout.arrowSize.height
        func point(_ x: CGFloat, _ down: CGFloat) -> CGPoint { CGPoint(x: x, y: top - down) }
        path.move(to: point(4, 3))
        path.addCurve(to: point(145, 28), control1: point(30, 18), control2: point(100, 6))
        path.addCurve(to: point(172, 96), control1: point(194, 52), control2: point(200, 94))
        path.addCurve(to: point(176, 64), control1: point(144, 98), control2: point(144, 60))
        path.addCurve(to: point(218, 152), control1: point(212, 70), control2: point(220, 110))
        path.move(to: point(204, 137))
        path.addLine(to: point(218, 155))
        path.addLine(to: point(232, 138))
        return path
    }()
}
