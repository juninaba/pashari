import CoreGraphics

/// Finds where the colour changes along one row or column of an image. A
/// boundary at 12 lies between the pixels 11 and 12.
enum PixelBoundaries {
    enum Axis {
        case horizontal, vertical
    }

    /// How much one colour channel (0 to 255) must change between two
    /// neighbouring pixels. Low enough for a pale grey card on white, and
    /// above the tiny steps of a gradient or a soft shadow.
    private static let minimumStep = 5

    /// The boundaries within `range` in ascending order. Both ends of the
    /// range count as boundaries, so the edge of the image always stops a
    /// measurement.
    static func find(in image: CGImage, along axis: Axis, line: Int, within range: Range<Int>) -> [Int] {
        let ends = [range.lowerBound, range.upperBound]
        guard let pixels = pixels(of: image, along: axis, line: line, within: range) else { return ends }

        // An antialiased edge changes over several pixels in a row. Those
        // steps go the same way, so they are one boundary, at the largest
        // step. A thin line changes there and back, which makes two.
        var boundaries: [Int] = []
        var previous: SIMD4<Int> = .zero
        var largest = 0
        for index in pixels.indices.dropFirst() {
            var step = pixels[index] &- pixels[index - 1]
            let size = max(step.max(), -step.min())
            if size < minimumStep { step = .zero }
            defer { previous = step }
            guard step != .zero else { continue }

            if (previous &* step).wrappedSum() > 0 {
                if size > largest {
                    largest = size
                    boundaries[boundaries.count - 1] = range.lowerBound + index
                }
            } else {
                largest = size
                boundaries.append(range.lowerBound + index)
            }
        }
        return [ends[0]] + boundaries + [ends[1]]
    }

    private static func pixels(
        of image: CGImage, along axis: Axis, line: Int, within range: Range<Int>
    ) -> [SIMD4<Int>]? {
        let rect = switch axis {
        case .horizontal: CGRect(x: range.lowerBound, y: line, width: range.count, height: 1)
        case .vertical: CGRect(x: line, y: range.lowerBound, width: 1, height: range.count)
        }
        // Its own colour space keeps the values as they are in the image.
        var colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        if let original = image.colorSpace, original.model == .rgb {
            colorSpace = original
        }
        guard
            let strip = image.cropping(to: rect), strip.width * strip.height == range.count,
            let context = CGContext(
                data: nil, width: strip.width, height: strip.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return nil
        }
        context.draw(strip, in: CGRect(x: 0, y: 0, width: strip.width, height: strip.height))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = axis == .horizontal ? 4 : context.bytesPerRow
        return range.indices.map { index in
            let pixel = bytes + (index - range.lowerBound) * stride
            return SIMD4(Int(pixel[0]), Int(pixel[1]), Int(pixel[2]), Int(pixel[3]))
        }
    }
}
