import Accelerate
import CoreGraphics

/// One pixel of an image, counted from its top-left corner.
struct PixelPoint: Hashable {
    var x: Int
    var y: Int
}

extension CGRect {
    /// The whole pixels from `a` to `b`, both included.
    init(pixelsFrom a: PixelPoint, to b: PixelPoint) {
        self.init(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(a.x - b.x) + 1,
            height: abs(a.y - b.y) + 1
        )
    }
}

/// Reads colours from an image. Only the pixels asked for are converted to
/// sRGB, so a tall scroll capture takes no second copy in memory.
struct PixelSampler {
    /// Pixels on each side of the middle one that count as nearby.
    static let nearbyRadius = 7

    let image: CGImage

    private var bounds: CGRect {
        CGRect(x: 0, y: 0, width: image.width, height: image.height)
    }

    /// The nearest pixel inside the image.
    func clamped(_ point: PixelPoint) -> PixelPoint {
        PixelPoint(
            x: min(max(point.x, 0), image.width - 1),
            y: min(max(point.y, 0), image.height - 1)
        )
    }

    /// The square of pixels around `point` that counts as nearby. It can
    /// reach past the edges of the image.
    static func nearby(_ point: PixelPoint) -> CGRect {
        CGRect(
            x: point.x - nearbyRadius,
            y: point.y - nearbyRadius,
            width: nearbyRadius * 2 + 1,
            height: nearbyRadius * 2 + 1
        )
    }

    /// The part of the image in `rect`, one pixel each. What lies outside
    /// the image is transparent.
    func magnified(_ rect: CGRect) -> CGImage? {
        guard let context = Self.makeContext(width: Int(rect.width), height: Int(rect.height)) else { return nil }
        let inside = rect.intersection(bounds)
        guard !inside.isEmpty, let part = image.cropping(to: inside) else { return nil }
        // Core Graphics counts from the bottom.
        context.draw(
            part,
            in: CGRect(
                x: inside.minX - rect.minX, y: rect.maxY - inside.maxY, width: inside.width, height: inside.height
            )
        )
        return context.makeImage()
    }

    /// Returns nil for a transparent pixel, or one outside the image.
    func color(at point: PixelPoint) -> PickedColor? {
        average(in: CGRect(pixelsFrom: point, to: point))
    }

    /// The average of the sRGB values, as in image editors. See-through
    /// pixels count for as much as they show.
    func average(in rect: CGRect) -> PickedColor? {
        var sums = [Double](repeating: 0, count: 4)
        var count = 0
        forEachStrip(in: rect) { strip in
            var buffer = vImage_Buffer(
                data: strip.pixels,
                height: vImagePixelCount(strip.height),
                width: vImagePixelCount(strip.width),
                rowBytes: strip.bytesPerRow
            )
            // How often each value occurs in each channel. From that the
            // sums are exact, and the slow part is left to Accelerate.
            var histogram = [vImagePixelCount](repeating: 0, count: 4 * 256)
            histogram.withUnsafeMutableBufferPointer { bins in
                var channels: [UnsafeMutablePointer<vImagePixelCount>?] = (0..<4).map { bins.baseAddress! + $0 * 256 }
                vImageHistogramCalculation_ARGB8888(&buffer, &channels, vImage_Flags(kvImageNoFlags))
            }
            for channel in 0..<4 {
                for value in 0..<256 {
                    sums[channel] += Double(value) * Double(histogram[channel * 256 + value])
                }
            }
            count += strip.width * strip.height
        }
        guard count > 0 else { return nil }
        let mean = sums.map { $0 / Double(count) }
        return PickedColor(premultipliedRed: mean[0], green: mean[1], blue: mean[2], alpha: mean[3])
    }

    /// The opaque pixel with the lowest luminance, and of equally dark ones
    /// the nearest to `point`. The strokes of dark text fade out at their
    /// edges, so the darkest pixel has the text's real colour. See-through
    /// pixels are left out: a window's shadow would always win.
    func darkest(in rect: CGRect, near point: PixelPoint) -> (color: PickedColor, point: PixelPoint)? {
        var best: (color: PickedColor, point: PixelPoint)?
        var bestLuminance = Float.infinity
        var bestDistance = Int.max
        forEachStrip(in: rect) { strip in
            Self.redLuminance.withUnsafeBufferPointer { reds in
                Self.greenLuminance.withUnsafeBufferPointer { greens in
                    Self.blueLuminance.withUnsafeBufferPointer { blues in
                        for row in 0..<strip.height {
                            var pixel = strip.pixels + row * strip.bytesPerRow
                            for column in 0..<strip.width {
                                defer { pixel += 4 }
                                guard pixel[3] == 255 else { continue }
                                let luminance = reds[Int(pixel[0])] + greens[Int(pixel[1])] + blues[Int(pixel[2])]
                                guard luminance <= bestLuminance else { continue }
                                let found = PixelPoint(x: strip.x + column, y: strip.y + row)
                                let dx = found.x - point.x
                                let dy = found.y - point.y
                                let distance = dx * dx + dy * dy
                                guard luminance < bestLuminance || distance < bestDistance else { continue }
                                bestLuminance = luminance
                                bestDistance = distance
                                best = (PickedColor(red: pixel[0], green: pixel[1], blue: pixel[2]), found)
                            }
                        }
                    }
                }
            }
        }
        return best
    }

    // MARK: - Reading pixels

    /// What each value of a channel adds to the luminance (WCAG 2).
    private static let redLuminance = luminance(weight: 0.2126)
    private static let greenLuminance = luminance(weight: 0.7152)
    private static let blueLuminance = luminance(weight: 0.0722)

    private static func luminance(weight: Double) -> [Float] {
        (0..<256).map { value in
            let encoded = Double(value) / 255
            let linear = encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
            return Float(linear * weight)
        }
    }

    /// Rows of pixels as red, green, blue and alpha, multiplied by the alpha.
    private struct Strip {
        let x: Int
        let y: Int
        let width: Int
        let height: Int
        let pixels: UnsafeMutablePointer<UInt8>
        let bytesPerRow: Int
    }

    private static let pixelsPerStrip = 1_000_000

    /// Goes through the part of `rect` inside the image a few rows at a time.
    private func forEachStrip(in rect: CGRect, _ body: (Strip) -> Void) {
        let area = rect.intersection(bounds)
        guard !area.isEmpty else { return }
        let width = Int(area.width)
        let rowsPerStrip = min(max(Self.pixelsPerStrip / width, 1), Int(area.height))
        guard let context = Self.makeContext(width: width, height: rowsPerStrip), let data = context.data else { return }

        var top = Int(area.minY)
        while top < Int(area.maxY) {
            let height = min(rowsPerStrip, Int(area.maxY) - top)
            let rows = CGRect(x: Int(area.minX), y: top, width: width, height: height)
            guard let part = image.cropping(to: rows) else { return }
            // The first row of the bitmap is the top one, which Core
            // Graphics counts as the last.
            context.draw(part, in: CGRect(x: 0, y: rowsPerStrip - height, width: width, height: height))
            body(
                Strip(
                    x: Int(area.minX), y: top, width: width, height: height,
                    pixels: data.assumingMemoryBound(to: UInt8.self), bytesPerRow: context.bytesPerRow
                )
            )
            top += height
        }
    }

    /// Drawing into it converts the image's colours, those of the display it
    /// was captured from, to sRGB.
    private static func makeContext(width: Int, height: Int) -> CGContext? {
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        // Replace what the strip before left, also where the image is
        // transparent.
        context?.setBlendMode(.copy)
        context?.interpolationQuality = .none
        return context
    }
}
