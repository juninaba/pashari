import CoreGraphics
import Foundation

struct PickedColor: Equatable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8
    let alpha: UInt8

    init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init?(premultipliedRed red: Double, green: Double, blue: Double, alpha: Double) {
        guard alpha.rounded() >= 1 else { return nil }
        func component(_ value: Double) -> UInt8 {
            UInt8(min(max((value * 255 / alpha).rounded(), 0), 255))
        }
        self.init(
            red: component(red),
            green: component(green),
            blue: component(blue),
            alpha: UInt8(min(alpha.rounded(), 255))
        )
    }

    var cgColor: CGColor {
        CGColor(
            srgbRed: CGFloat(red) / 255,
            green: CGFloat(green) / 255,
            blue: CGFloat(blue) / 255,
            alpha: CGFloat(alpha) / 255
        )
    }

    var hsl: (hue: Int, saturation: Int, lightness: Int) {
        let r = Double(red) / 255
        let g = Double(green) / 255
        let b = Double(blue) / 255
        let highest = max(r, g, b)
        let lowest = min(r, g, b)
        let range = highest - lowest
        let lightness = (highest + lowest) / 2

        var hue = 0.0
        var saturation = 0.0
        if range > 0 {
            saturation = range / (1 - abs(2 * lightness - 1))
            if highest == r {
                hue = (g - b) / range
            } else if highest == g {
                hue = (b - r) / range + 2
            } else {
                hue = (r - g) / range + 4
            }
            if hue < 0 { hue += 6 }
        }
        return (
            hue: Int((hue * 60).rounded()) % 360,
            saturation: Int((saturation * 100).rounded()),
            lightness: Int((lightness * 100).rounded())
        )
    }
}

enum ColorFormat: String, CaseIterable, Identifiable {
    case hex, rgb, hsl

    var id: Self { self }

    var label: String {
        rawValue.uppercased()
    }

    func code(for color: PickedColor) -> String {
        let isOpaque = color.alpha == 255
        switch self {
        case .hex:
            let digits = [color.red, color.green, color.blue] + (isOpaque ? [] : [color.alpha])
            return "#" + digits.map { String(format: "%02X", $0) }.joined()
        case .rgb:
            let components = "\(color.red), \(color.green), \(color.blue)"
            return isOpaque ? "rgb(\(components))" : "rgba(\(components), \(Self.fraction(color.alpha)))"
        case .hsl:
            let (hue, saturation, lightness) = color.hsl
            let components = "\(hue), \(saturation)%, \(lightness)%"
            return isOpaque ? "hsl(\(components))" : "hsla(\(components), \(Self.fraction(color.alpha)))"
        }
    }

    private static func fraction(_ alpha: UInt8) -> String {
        let value = Double(alpha) / 255
        let short = (value * 100).rounded() / 100
        let isExact = UInt8((short * 255).rounded()) == alpha
        return "\(isExact ? short : (value * 1000).rounded() / 1000)"
    }
}

extension Preferences {
    private static let colorFormatKey = "colorFormat"

    static func colorFormat(in defaults: UserDefaults = .standard) -> ColorFormat {
        defaults.string(forKey: colorFormatKey).flatMap(ColorFormat.init(rawValue:)) ?? .hex
    }

    static func setColorFormat(_ format: ColorFormat, in defaults: UserDefaults = .standard) {
        defaults.set(format.rawValue, forKey: colorFormatKey)
    }
}
