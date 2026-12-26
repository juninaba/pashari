import SwiftUI

/// The magnifier next to the pointer: the pixels around it, the colour and
/// its codes.
struct EyedropperLoupe: View {
    static let pixelSize: CGFloat = 8

    let sample: Eyedropper.Sample?
    let format: ColorFormat
    let justCopied: String?

    var body: some View {
        if let sample {
            HStack(alignment: .top, spacing: 12) {
                magnifier(sample)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        swatch(sample.color)
                        Text(title(of: sample))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    codes(sample)
                    Spacer(minLength: 0)
                    footer
                }
                .frame(width: 208, alignment: .leading)
            }
            .frame(height: Self.pixelSize * CGFloat(PixelSampler.nearbyRadius * 2 + 1))
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: EditorStyle.header))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.18), lineWidth: 1)
            )
        }
    }

    private func magnifier(_ sample: Eyedropper.Sample) -> some View {
        let side = Self.pixelSize * CGFloat(PixelSampler.nearbyRadius * 2 + 1)
        return ZStack(alignment: .topLeading) {
            // Shows where the picture ends or is transparent.
            Checkerboard()
            if let magnified = sample.magnified {
                // `Image` softens the edges of the pixels, even with its
                // interpolation turned off.
                Canvas { context, size in
                    context.withCGContext { context in
                        context.interpolationQuality = .none
                        context.translateBy(x: 0, y: size.height)
                        context.scaleBy(x: 1, y: -1)
                        context.draw(magnified, in: CGRect(origin: .zero, size: size))
                    }
                }
            }
            pixelFrame(PixelSampler.nearbyRadius, PixelSampler.nearbyRadius, color: .white)
            if let darkest = sample.darkestPixel {
                let column = darkest.x - sample.pixel.x + PixelSampler.nearbyRadius
                let row = darkest.y - sample.pixel.y + PixelSampler.nearbyRadius
                let columns = 0...(PixelSampler.nearbyRadius * 2)
                // In an area it can be somewhere else altogether.
                if columns.contains(column), columns.contains(row) {
                    pixelFrame(column, row, color: Color(nsColor: .controlAccentColor))
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary.opacity(0.25), lineWidth: 1))
    }

    /// With a dark line around it, to show on every colour.
    private func pixelFrame(_ column: Int, _ row: Int, color: Color) -> some View {
        Rectangle()
            .strokeBorder(color, lineWidth: 1.5)
            .frame(width: Self.pixelSize + 3, height: Self.pixelSize + 3)
            .background(Rectangle().stroke(.black.opacity(0.7), lineWidth: 1))
            .offset(x: CGFloat(column) * Self.pixelSize - 1.5, y: CGFloat(row) * Self.pixelSize - 1.5)
    }

    private func swatch(_ color: PickedColor?) -> some View {
        ColorSwatch(color: color, size: 18)
    }

    private func title(of sample: Eyedropper.Sample) -> String {
        guard let area = sample.area else {
            return sample.picksDarkest
                ? String(localized: "Darkest Nearby")
                : String(localized: "Pixel Color")
        }
        let size = "\(Int(area.width)) × \(Int(area.height)) px"
        return sample.picksDarkest
            ? String(localized: "Darkest in \(size)")
            : String(localized: "Average of \(size)")
    }

    @ViewBuilder
    private func codes(_ sample: Eyedropper.Sample) -> some View {
        if let color = sample.color {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(ColorFormat.allCases) { format in
                    let isChosen = format == self.format
                    Text(verbatim: format.code(for: color))
                        .font(.system(size: 12, weight: isChosen ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(isChosen ? .primary : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            // The footer gives way, not the codes.
            .layoutPriority(1)
        } else {
            Text(sample.isPending ? String(localized: "Release to copy") : String(localized: "Transparent"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let justCopied {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(EditorStyle.accent)
                Text(String(localized: "Copied \(justCopied)"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .font(.system(size: 11, weight: .semibold))
        } else {
            Text(String(localized: "Click to copy, drag for the average.\nHold ⌥ for the darkest color."))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
    }
}

/// In the toolbar while the Pick Color tool is chosen, in place of the
/// colours and sizes for marks.
struct EyedropperControls: View {
    let eyedropper: Eyedropper

    var body: some View {
        ForEach(ColorFormat.allCases) { format in
            formatButton(format)
        }
        Divider().frame(height: 18).padding(.horizontal, 4)
        if eyedropper.isUnavailable {
            message(String(localized: "Colors could not be read"))
        } else if let color = eyedropper.lastCopied {
            Button(action: eyedropper.copyAgain) {
                HStack(spacing: 6) {
                    ColorSwatch(color: color, size: 16)
                    Text(verbatim: eyedropper.format.code(for: color))
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(width: Self.resultWidth, height: 30, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Copy Again"))
            .accessibilityLabel(String(localized: "Copy Again"))
            .accessibilityValue(eyedropper.format.code(for: color))
        } else {
            message(String(localized: "Click the picture to copy a color"))
        }
    }

    /// The same for the hint and the code, so nothing moves when copying.
    private static let resultWidth: CGFloat = 164

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .frame(width: Self.resultWidth, height: 30, alignment: .leading)
    }

    private func formatButton(_ format: ColorFormat) -> some View {
        let isSelected = eyedropper.format == format
        return Button {
            eyedropper.format = format
        } label: {
            Text(verbatim: format.label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 42, height: 30)
                .background(Capsule().fill(isSelected ? EditorStyle.accent : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ColorSwatch: View {
    let color: PickedColor?
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        ZStack {
            Checkerboard()
            if let color {
                Color(cgColor: color.cgColor)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.3), lineWidth: 1))
    }
}

/// Like the grid behind a cutout on the canvas, with smaller squares.
private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let side: CGFloat = 4
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.95)))
            var squares = Path()
            for row in 0..<Int((size.height / side).rounded(.up)) {
                for column in 0..<Int((size.width / side).rounded(.up)) where (row + column).isMultiple(of: 2) {
                    squares.addRect(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side))
                }
            }
            context.fill(squares, with: .color(Color(white: 0.84)))
        }
    }
}
