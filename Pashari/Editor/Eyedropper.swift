import AppKit
import Observation

@Observable
final class Eyedropper {
    struct Sample: Equatable {
        let pixel: PixelPoint
        let area: CGRect?
        let picksDarkest: Bool
        var color: PickedColor?
        var darkestPixel: PixelPoint?
        var isPending = false
        let magnified: CGImage?

        var noColorText: String {
            if isPending { return String(localized: "Release to copy") }
            return picksDarkest ? String(localized: "No opaque pixels") : String(localized: "Transparent")
        }
    }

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

    private(set) var justCopied: String? {
        didSet { onChange?() }
    }

    private(set) var isUnavailable = false

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var copyText: (String) -> Bool = { Clipboard.copy(text: $0) }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let renderImage: () throws -> CGImage
    @ObservationIgnored private var sampler: PixelSampler?
    @ObservationIgnored private var anchor: PixelPoint?
    @ObservationIgnored private var confirmation: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, renderImage: @escaping () throws -> CGImage) {
        self.defaults = defaults
        self.renderImage = renderImage
        format = Preferences.colorFormat(in: defaults)
    }

    var hasArea: Bool { sample?.area != nil }

    func look(at pixel: PixelPoint, darkest: Bool) {
        anchor = nil
        show(pixel, darkest: darkest)
    }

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

    func hide() {
        anchor = nil
        if sample != nil { sample = nil }
        confirmation?.cancel()
        if justCopied != nil { justCopied = nil }
    }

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
