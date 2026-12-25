import Accelerate
import CoreGraphics
import CoreVideo

/// Cuts a subject out along Vision's mask, without the old background's
/// colour along its edge.
///
/// A pixel on the edge shows a mix: `pixel = share × subject + (1 − share) ×
/// background`. Making it transparent alone keeps that mix, so a green
/// background leaves a green outline. Here the plain subject and background
/// colours are taken from both sides of the edge, and the background's part
/// is subtracted. Pixels that are surely the subject keep their exact colours.
nonisolated enum CutoutEdge {
    static func cut(_ image: CGImage, along mask: CVPixelBuffer) throws -> CGImage {
        let width = image.width
        let height = image.height
        guard CVPixelBufferGetWidth(mask) == width, CVPixelBufferGetHeight(mask) == height,
              CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent32Float,
              // The image's own colour space, so that no colour is converted.
              let context = makeContext(width: width, height: height, space: image.colorSpace)
                ?? makeContext(width: width, height: height, space: CGColorSpace(name: CGColorSpace.sRGB)),
              let pixels = context.data?.assumingMemoryBound(to: SIMD4<UInt8>.self)
        else {
            throw CaptureError.cannotApplyEdits
        }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else {
            throw CaptureError.cannotApplyEdits
        }
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { throw CaptureError.cannotApplyEdits }
        var opacity = vImage_Buffer(
            data: base, height: vImagePixelCount(height), width: vImagePixelCount(width),
            rowBytes: CVPixelBufferGetBytesPerRow(mask)
        )

        // Vision works on a copy of the image squeezed into 512 × 512 pixels,
        // and stretches its mask. The blur and error along the edge grow with
        // the image, and so do the distances here. In a tall scroll capture
        // they are longer down than across.
        let across = max(1, Int((Double(width) / 512).rounded()))
        let down = max(1, Int((Double(height) / 512).rounded()))
        var lowest = try vImage_Buffer(width: width, height: height, bitsPerPixel: 32)
        defer { lowest.free() }
        var highest = try vImage_Buffer(width: width, height: height, bitsPerPixel: 32)
        defer { highest.free() }
        let kernelWidth = vImagePixelCount(across * 2 + 1)
        let kernelHeight = vImagePixelCount(down * 2 + 1)
        guard vImageMin_PlanarF(&opacity, &lowest, nil, 0, 0, kernelHeight, kernelWidth, 0) == kvImageNoError,
              vImageMax_PlanarF(&opacity, &highest, nil, 0, 0, kernelHeight, kernelWidth, 0) == kvImageNoError
        else {
            throw CaptureError.cannotApplyEdits
        }

        let rowLength = context.bytesPerRow / MemoryLayout<SIMD4<UInt8>>.stride
        var subject = ColorGrid(width: width, height: height, cell: min(across, down) * 2)
        var background = subject
        for y in 0..<height {
            let row = pixels + y * rowLength
            let shares = opacity.row(y)
            let low = lowest.row(y)
            let high = highest.row(y)
            // Close to the edge a pixel may be mixed even where the mask is
            // sure, so it counts for less. It still has to count: a strap or
            // a stalk is all edge, and would borrow its colour from afar.
            for x in 0..<width where row[x].w == 255 {
                if shares[x] > solid {
                    subject.add(color(of: row[x]), weight: low[x] > solid ? 1 : 0.25, x: x, y: y)
                } else if shares[x] < clear {
                    background.add(color(of: row[x]), weight: high[x] < clear ? 1 : 0.25, x: x, y: y)
                }
            }
        }
        let subjects = subject.filled()
        let backgrounds = background.filled()

        for y in 0..<height {
            let row = pixels + y * rowLength
            let shares = opacity.row(y)
            let high = highest.row(y)
            for x in 0..<width {
                // Where the mask is sure, the subject keeps its own colours,
                // however thin its details are. And what shines through a
                // see-through screenshot is unknown. In both cases the mask
                // is applied as it is.
                guard let subjects, let backgrounds, row[x].w == 255, shares[x] <= solid, high[x] >= clear else {
                    row[x] = premultiplied(SIMD4<Float>(row[x]) / 255, by: shares[x])
                    continue
                }
                row[x] = unmix(
                    color(of: row[x]), share: shares[x],
                    subject: subjects[0].sample(x: x, y: y),
                    background: backgrounds[0].sample(x: x, y: y),
                    // A wider look, to tell a plain background from a pattern.
                    surroundings: backgrounds[min(2, backgrounds.count - 1)].sample(x: x, y: y)
                )
            }
        }
        guard let result = context.makeImage() else { throw CaptureError.cannotApplyEdits }
        return result
    }

    /// Opacities this close to 1 or 0 count as only subject or only background.
    private static let solid: Float = 0.98
    private static let clear: Float = 0.02

    private static func unmix(
        _ pixel: SIMD3<Float>, share maskShare: Float,
        subject: ColorGrid.Sample, background: ColorGrid.Sample, surroundings: ColorGrid.Sample
    ) -> SIMD4<UInt8> {
        // Where the pixel lies between the two colours tells the subject's
        // share more sharply than the mask does, but only when both sides are
        // plain and differ. The more they vary, the more the mask counts. It
        // also counts where it is almost sure, and for a colour that no mix
        // of the two gives: both hint at a thin detail of the subject.
        let difference = subject.color - background.color
        let offset = pixel - background.color
        let contrast = (difference * difference).sum()
        let along = (offset * difference).sum()
        let stray = offset - difference * min(max(along / max(contrast, 0.0001), 0), 1)
        let trustInMask = 0.05 + 30 * surroundings.variance + 3 * subject.variance
            + 3 * pow(maskShare, 16) + max(60, 600 * pow(maskShare, 6)) * (stray * stray).sum()
        let estimate = (along + trustInMask * maskShare) / (contrast + trustInMask)
        // Near misses count as all or nothing, or they leave specks.
        let share = min(max((estimate - 0.04) / 0.92, 0), 1)

        // What the two colours do not explain is the subject's own detail.
        let detail = pixel - subject.color * share - background.color * (1 - share)
        let color = (subject.color + share * detail).clamped(lowerBound: .zero, upperBound: .one)
        return premultiplied(SIMD4(color, 1), by: share)
    }

    private static func color(of pixel: SIMD4<UInt8>) -> SIMD3<Float> {
        SIMD3(Float(pixel.x), Float(pixel.y), Float(pixel.z)) / 255
    }

    private static func premultiplied(_ color: SIMD4<Float>, by share: Float) -> SIMD4<UInt8> {
        SIMD4<UInt8>((color * share * 255).rounded(.toNearestOrAwayFromZero))
    }

    private static func makeContext(width: Int, height: Int, space: CGColorSpace?) -> CGContext? {
        guard let space, space.model == .rgb else { return nil }
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}

/// Average colours in square cells. Cells without a colour of their own
/// borrow it from ever larger cells around them.
private nonisolated struct ColorGrid {
    struct Sample {
        let color: SIMD3<Float>
        /// How much the colour varies around here; 0 for a plain area.
        let variance: Float
    }

    private let columns: Int
    private let rows: Int
    /// The side of a cell, in pixels.
    private let cell: Int
    /// Red, green, blue and the sum of their squares, times the weight.
    private var values: [SIMD4<Float>]
    /// The covered part of each cell, 0 to 1.
    private var weights: [Float]

    init(width: Int, height: Int, cell: Int) {
        self.init(columns: (width + cell - 1) / cell, rows: (height + cell - 1) / cell, cell: cell)
    }

    private init(columns: Int, rows: Int, cell: Int) {
        self.columns = columns
        self.rows = rows
        self.cell = cell
        values = Array(repeating: .zero, count: columns * rows)
        weights = Array(repeating: 0, count: columns * rows)
    }

    mutating func add(_ color: SIMD3<Float>, weight: Float, x: Int, y: Int) {
        let index = y / cell * columns + x / cell
        let weight = weight / Float(cell * cell)
        values[index] += SIMD4(color, (color * color).sum()) * weight
        weights[index] += weight
    }

    /// Grids without gaps, each with cells twice as large as the one before.
    /// Nil when no colour was added at all.
    func filled() -> [ColorGrid]? {
        var result = self
        guard columns > 1 || rows > 1 else {
            guard weights[0] > 0 else { return nil }
            result.values[0] /= weights[0]
            return [result]
        }
        var half = ColorGrid(columns: (columns + 1) / 2, rows: (rows + 1) / 2, cell: cell * 2)
        for index in values.indices {
            let target = index / columns / 2 * half.columns + index % columns / 2
            half.values[target] += values[index] / 4
            half.weights[target] += weights[index] / 4
        }
        guard let larger = half.filled() else { return nil }
        for index in values.indices {
            // An eighth of a cell is enough to speak for itself.
            let own = min(weights[index] * 8, 1)
            guard own < 1 else {
                result.values[index] /= weights[index]
                continue
            }
            let borrowed = larger[0].value(
                x: (Float(index % columns) + 0.5) * Float(cell), y: (Float(index / columns) + 0.5) * Float(cell)
            )
            result.values[index] = values[index] * 8 + borrowed * (1 - own)
        }
        return [result] + larger
    }

    /// The colour around a pixel, blended between the nearest cells.
    func sample(x: Int, y: Int) -> Sample {
        let value = value(x: Float(x) + 0.5, y: Float(y) + 0.5)
        let color = SIMD3(value.x, value.y, value.z)
        return Sample(color: color, variance: max(value.w - (color * color).sum(), 0))
    }

    private func value(x: Float, y: Float) -> SIMD4<Float> {
        let column = min(max(x / Float(cell) - 0.5, 0), Float(columns - 1))
        let row = min(max(y / Float(cell) - 0.5, 0), Float(rows - 1))
        let left = Int(column), top = Int(row)
        let right = min(left + 1, columns - 1), bottom = min(top + 1, rows - 1)
        let across = column - Float(left), down = row - Float(top)
        let upper = values[top * columns + left] * (1 - across) + values[top * columns + right] * across
        let lower = values[bottom * columns + left] * (1 - across) + values[bottom * columns + right] * across
        return upper * (1 - down) + lower * down
    }
}

private nonisolated extension vImage_Buffer {
    func row(_ y: Int) -> UnsafePointer<Float> {
        UnsafePointer(data.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self))
    }
}
