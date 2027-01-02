import AppKit
import QuartzCore

enum ThumbnailStyle {
    static let paper = CGColor(srgbRed: 251 / 255, green: 248 / 255, blue: 241 / 255, alpha: 1)
    static let badge = CGColor(srgbRed: 207 / 255, green: 70 / 255, blue: 55 / 255, alpha: 1)

    static let cornerRadius: CGFloat = 12
    static let pictureCornerRadius: CGFloat = 5

    static func colors(for appearance: NSAppearance) -> Colors {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }

    struct Colors {
        let paper: CGColor
        let edge: CGColor
        let pictureBackground: CGColor
        let pictureEdge: CGColor
        let tornEdge: CGColor
        let ink: NSColor
        let warning: NSColor

        static let light = Colors(
            paper: ThumbnailStyle.paper,
            edge: CGColor(gray: 0, alpha: 0.12),
            pictureBackground: CGColor(srgbRed: 236 / 255, green: 231 / 255, blue: 220 / 255, alpha: 1),
            pictureEdge: CGColor(gray: 0, alpha: 0.14),
            tornEdge: CGColor(gray: 0, alpha: 0.42),
            ink: NSColor(srgbRed: 47 / 255, green: 76 / 255, blue: 143 / 255, alpha: 1),
            warning: NSColor(srgbRed: 207 / 255, green: 70 / 255, blue: 55 / 255, alpha: 1)
        )
        static let dark = Colors(
            paper: CGColor(srgbRed: 44 / 255, green: 42 / 255, blue: 40 / 255, alpha: 1),
            edge: CGColor(gray: 1, alpha: 0.14),
            pictureBackground: CGColor(srgbRed: 33 / 255, green: 32 / 255, blue: 31 / 255, alpha: 1),
            pictureEdge: CGColor(gray: 1, alpha: 0.1),
            tornEdge: CGColor(gray: 1, alpha: 0.42),
            ink: NSColor(srgbRed: 150 / 255, green: 190 / 255, blue: 245 / 255, alpha: 1),
            warning: NSColor(srgbRed: 255 / 255, green: 120 / 255, blue: 105 / 255, alpha: 1)
        )
    }
}

enum ThumbnailMotion {
    static var isReduced: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func spring(keyPath: String, from: Any?, to: Any?) -> CASpringAnimation {
        let animation = CASpringAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.mass = 1
        animation.stiffness = 260
        animation.damping = 15
        animation.duration = animation.settlingDuration
        return animation
    }

    static func fade(from: Float, to: Float, duration: CFTimeInterval) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return animation
    }
}

extension CALayer {
    static func withoutAnimation(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}
