import AppKit
import Observation

/// What the Pick Color tool is looking at, and what it copies.
///
/// It reads the picture as Copy and Save would write it, with the marks and
/// the crop applied. A colour under a black box or a blur, or outside the
/// crop, is therefore out of reach, also for the magnifier.
///
/// Positions are pixels of that picture, not image points: a Retina
/// screenshot has two in each direction for every point.
@Observable
final class Eyedropper {
    struct Sample: Equatable {
        /// The pixel under the pointer, or the one the arrow keys are on.
        let pixel: PixelPoint
        /// The pixels marked by a drag or with Shift and the arrow keys.
        let area: CGRect?
        /// Look for the darkest pixel, in the area or nearby.
        let picksDarkest: Bool
        /// nil where the picture is transparent, or while `isPending`.
        var color: PickedColor?
        /// Where the darkest pixel is.
        var darkestPixel: PixelPoint?
        /// The area is so large that its colour is only worked out to be
        /// copied, not on every move of the pointer.
        var isPending = false
        let magnified: CGImage?

        /// In place of the codes. The darkest pixel is only looked for among
        /// opaque ones, so there can be colours all the same.
        var noColorText: String {
            if isPending { return String(localized: "Release to copy") }
            return picksDarkest ? String(localized: "No opaque pixels") : String(localized: "Transparent")
        }
    }

    /// Around 40 ms of work.
    private static let largestLiveArea: CGFloat = 16_000_000

    private(set) var sample: Sample? {
        didSet { onChange?() }
    }

    var format: ColorFormat {
        didSet {
            Preferences.setColorFormat(format, in: defaults)
            onChange?()
        }
    }

    private(set) var lastCopied: PickedColor?

    /// The code to confirm next to the pointer, for a moment after copying.
    private(set) var justCopied: String? {
        didSet { onChange?() }
    }

    /// The marks could not be applied to the picture, so there is nothing
    /// safe to read. Reading the original could show what a blur hides.
    private(set) var isUnavailable = false

    @ObservationIgnored var onChange: (() -> Void)?
    /// Replaced in tests, which must leave the user's clipboard alone.
    @ObservationIgnored var copyText: (String) -> Bool = { Clipboard.copy(text: $0) }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let renderImage: () throws -> CGImage
    @ObservationIgnored private var sampler: PixelSampler?
    /// The corner of the marked area that stays in place.
    @ObservationIgnored private var anchor: PixelPoint?
    @ObservationIgnored private var confirmation: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, renderImage: @escaping () throws -> CGImage) {
        self.defaults = defaults
        self.renderImage = renderImage
        format = Preferences.colorFormat(in: defaults)
    }

    // MARK: - Looking

    var hasArea: Bool { sample?.area != nil }

    func look(at pixel: PixelPoint, darkest: Bool) {
        anchor = nil
        show(pixel, darkest: darkest)
    }

    /// Marks the pixels from `start`, or from where the marked area began.
    func extendArea(from start: PixelPoint, to pixel: PixelPoint, darkest: Bool) {
        if anchor == nil { anchor = start }
        show(pixel, darkest: darkest)
    }

    func setPicksDarkest(_ darkest: Bool) {
        guard let sample, sample.picksDarkest != darkest else { return }
        show(sample.pixel, darkest: darkest)
    }

    func clearArea() {
        anchor = nil
        if let sample { show(sample.pixel, darkest: sample.picksDarkest) }
    }

    /// Puts the magnifier away.
    func hide() {
        anchor = nil
        if sample != nil { sample = nil }
        confirmation?.cancel()
        if justCopied != nil { justCopied = nil }
    }

    /// Call when the marks, the crop or the image changed, and when the tool
    /// is put away. The picture is rendered again when it is next needed.
    func forgetImage() {
        hide()
        sampler = nil
        isUnavailable = false
    }

    private func show(_ pixel: PixelPoint, darkest: Bool) {
        guard let sampler = loadedSampler() else { return hide() }
        let pixel = sampler.clamped(pixel)
        let area = anchor.map { CGRect(pixelsFrom: sampler.clamped($0), to: pixel) }
        var next = Sample(
            pixel: pixel,
            area: area,
            picksDarkest: darkest,
            magnified: sampler.magnified(PixelSampler.nearby(pixel))
        )
        if let area, area.width * area.height > Self.largestLiveArea {
            next.isPending = true
        } else {
            Self.findColor(of: &next, with: sampler)
        }
        sample = next
    }

    private static func findColor(of sample: inout Sample, with sampler: PixelSampler) {
        sample.isPending = false
        if sample.picksDarkest {
            let found = sampler.darkest(in: sample.area ?? PixelSampler.nearby(sample.pixel), near: sample.pixel)
            sample.color = found?.color
            sample.darkestPixel = found?.point
        } else if let area = sample.area {
            sample.color = sampler.average(in: area)
        } else {
            sample.color = sampler.color(at: sample.pixel)
        }
    }

    private func loadedSampler() -> PixelSampler? {
        if sampler == nil, !isUnavailable {
            do {
                sampler = PixelSampler(image: try renderImage())
            } catch {
                isUnavailable = true
            }
        }
        return sampler
    }

    /// For VoiceOver, when the arrow keys have moved on.
    func announceSample() {
        guard let sample, !sample.isPending else { return }
        announce(sample.color.map(format.code(for:)) ?? sample.noColorText, priority: .medium)
    }

    private func announce(_ text: String, priority: NSAccessibilityPriorityLevel) {
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: priority.rawValue]
        )
    }

    // MARK: - Copying

    /// Copies the colour on show. Beeps where there is none.
    func copy() {
        if var pending = sample, pending.isPending, let sampler = loadedSampler() {
            Self.findColor(of: &pending, with: sampler)
            sample = pending
        }
        guard let color = sample?.color else {
            NSSound.beep()
            return
        }
        copy(color)
    }

    /// Copies the last colour once more, say in another format.
    func copyAgain() {
        guard let lastCopied else { return }
        copy(lastCopied)
    }

    private func copy(_ color: PickedColor) {
        let code = format.code(for: color)
        confirmation?.cancel()
        guard copyText(code) else {
            justCopied = nil
            NSSound.beep()
            return
        }
        lastCopied = color
        justCopied = code
        announce(String(localized: "Copied \(code)"), priority: .high)
        confirmation = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.justCopied = nil
        }
    }
}
