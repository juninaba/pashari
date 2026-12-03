import AppKit

/// The small bar next to the area or window of a recording. While the frame is
/// adjusted it shows the frame's size, audio toggles, Cancel and Record; while
/// recording, how long and how large the recording is so far, and Stop.
///
/// It never takes the keyboard: while the frame is adjusted the overlay
/// has it, for Return and Escape, and while recording the app being
/// recorded keeps it, so that what the user types reaches that app.
final class RecordingControlPanel: NSPanel {
    enum Status: Equatable {
        /// The frame's size, in points.
        case adjusting(CGSize)
        case preparing
        /// `bytes` is how much of the recording is on disk.
        case recording(elapsed: TimeInterval, bytes: Int)
    }

    var onRecord: (() -> Void)?
    var onCancel: (() -> Void)?
    var onStop: (() -> Void)?
    var onSelectFormat: ((RecordingFormat) -> Void)?
    var onToggleSystemAudio: (() -> Void)?
    var onToggleMicrophone: (() -> Void)?
    /// Ends the recording when a modal dialog opens (see `ModalPresentation`).
    var onInterrupt: (() -> Void)?

    var format: RecordingFormat = .mp4 {
        didSet { updateControls() }
    }

    var audio: RecordingAudio = .none {
        didSet { updateControls() }
    }

    private(set) var status: Status = .preparing
    private var areButtonsDisabled = false
    private let dot = NSView()
    private let sizeLabel = NSTextField(labelWithString: "")
    let formatControl = FormatSegmentedControl()
    let systemAudioButton = AudioToggleButton(
        onSymbol: "speaker.wave.2.fill",
        offSymbol: "speaker.slash",
        label: String(localized: "System audio"),
        onToolTip: String(localized: "System audio: On"),
        offToolTip: String(localized: "System audio: Off"),
        identifier: "recording.systemAudio"
    )
    let microphoneButton = AudioToggleButton(
        onSymbol: "mic.fill",
        offSymbol: "mic.slash",
        label: String(localized: "Microphone"),
        onToolTip: String(localized: "Microphone: On"),
        offToolTip: String(localized: "Microphone: Off"),
        identifier: "recording.microphone"
    )
    private let timeLabel = NSTextField(labelWithString: "")
    private let bytesLabel = NSTextField(labelWithString: "")
    private let cancelButton = PanelButton(title: String(localized: "Cancel"))
    private let recordButton = PanelButton(title: String(localized: "Record"))
    private let stopButton = PanelButton(title: String(localized: "Stop"))

    private static let preparingText = String(localized: "Getting ready…")

    init() {
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = OverlayPanel.windowLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        hidesOnDeactivate = false
        worksWhenModal = true
        isReleasedWhenClosed = false
        // It may sit over something the user wants to see.
        isMovableByWindowBackground = true
        appearance = NSAppearance(named: .darkAqua)
        contentView = makeContent()
        updateControls()
        show(.adjusting(.zero))
    }

    override var canBecomeKey: Bool { false }

    func show(_ status: Status) {
        self.status = status
        var isRecording = false
        switch status {
        case .adjusting(let size):
            sizeLabel.stringValue = "\(Int(size.width)) × \(Int(size.height))"
        case .preparing:
            timeLabel.stringValue = Self.preparingText
            bytesLabel.stringValue = ""
        case .recording(let elapsed, let bytes):
            timeLabel.stringValue = "\(Self.time(elapsed)) / \(Self.time(RecordingWriter.maximumDuration.seconds))"
            bytesLabel.stringValue = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            isRecording = true
        }
        let isAdjusting = if case .adjusting = status { true } else { false }
        for view in [sizeLabel, formatControl, systemAudioButton, microphoneButton, cancelButton, recordButton] as [NSView] {
            view.isHidden = !isAdjusting
        }
        // The same width from "Getting ready…" on, so that Stop keeps its
        // place.
        for view in [dot, timeLabel, bytesLabel, stopButton] {
            view.isHidden = isAdjusting
        }
        dot.layer?.backgroundColor = (isRecording ? NSColor.systemRed : NSColor.secondaryLabelColor).cgColor
        setContentSize(contentView?.fittingSize ?? frame.size)
    }

    func disableButtons() {
        areButtonsDisabled = true
        [cancelButton, recordButton, stopButton].forEach { $0.isEnabled = false }
        updateControls()
    }

    private func updateControls() {
        formatControl.selectedFormat = format
        formatControl.isEnabled = !areButtonsDisabled
        let audioSupported = format.supportsAudio
        systemAudioButton.isActive = audioSupported && audio.systemAudio
        microphoneButton.isActive = audioSupported && audio.microphone
        systemAudioButton.isUnavailable = !audioSupported
        microphoneButton.isUnavailable = !audioSupported
        systemAudioButton.isEnabled = !areButtonsDisabled && audioSupported
        microphoneButton.isEnabled = !areButtonsDisabled && audioSupported
    }

    /// Places the bar next to `rect` (in AppKit screen coordinates) on `screen`,
    /// and raises it in front of any overlay at the same window level.
    func place(nextTo rect: CGRect, on screen: NSScreen) {
        let frame = ControlBarPlacement.frame(ofSize: frame.size, nextTo: rect, in: screen.visibleFrame)
        setFrame(frame, display: false)
        // Each time: a click on an overlay brings it to the front, over the
        // bar, which lies at the same level, and so does the recording's
        // overlay when it comes on screen. The buttons would no longer be
        // reached, or the bar would be dimmed.
        orderFrontRegardless()
    }

    /// Ends any active recording before a modal dialog opens.
    static func interruptRecording() {
        for panel in NSApp.windows.compactMap({ $0 as? RecordingControlPanel }) where panel.isVisible {
            panel.onInterrupt?()
        }
    }

    static func time(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    private func makeContent() -> NSView {
        let background = NSVisualEffectView()
        // The frosted look of the system's floating panels. `.active` keeps
        // it from turning grey because Pashari is not the active app.
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        background.layer?.masksToBounds = true

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        for label in [sizeLabel, timeLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            label.textColor = .labelColor
        }
        bytesLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        bytesLabel.textColor = .secondaryLabelColor
        bytesLabel.alignment = .right

        formatControl.onSelect = { [weak self] in self?.onSelectFormat?($0) }
        systemAudioButton.handler = { [weak self] in self?.onToggleSystemAudio?() }
        microphoneButton.handler = { [weak self] in self?.onToggleMicrophone?() }
        cancelButton.handler = { [weak self] in self?.onCancel?() }
        // The bar is never key, so no button of it shows as the default
        // one: Record gets the red dot of recording instead. Return reaches
        // the overlay, which has the keyboard, and does the same.
        Self.give(recordButton, symbol: "circle.fill", tint: .systemRed)
        recordButton.handler = { [weak self] in self?.onRecord?() }
        Self.give(stopButton, symbol: "stop.fill", tint: nil)
        stopButton.handler = { [weak self] in self?.onStop?() }

        let stack = NSStackView(views: [
            sizeLabel,
            formatControl,
            systemAudioButton,
            microphoneButton,
            dot,
            timeLabel,
            bytesLabel,
            cancelButton,
            recordButton,
            stopButton,
        ])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.setCustomSpacing(14, after: sizeLabel)
        stack.setCustomSpacing(8, after: formatControl)
        stack.setCustomSpacing(6, after: systemAudioButton)
        stack.setCustomSpacing(16, after: microphoneButton)
        stack.setCustomSpacing(12, after: timeLabel)
        stack.setCustomSpacing(16, after: bytesLabel)
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)

        // Wide enough for every text they can show, so that the bar keeps
        // its size while recording, and its buttons their place.
        let longestTime = "\(Self.time(599)) / \(Self.time(599))"
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            formatControl.heightAnchor.constraint(equalTo: cancelButton.heightAnchor),
            systemAudioButton.widthAnchor.constraint(equalToConstant: 28),
            systemAudioButton.heightAnchor.constraint(equalTo: cancelButton.heightAnchor),
            microphoneButton.widthAnchor.constraint(equalToConstant: 28),
            microphoneButton.heightAnchor.constraint(equalTo: cancelButton.heightAnchor),
            sizeLabel.widthAnchor.constraint(equalToConstant: Self.width(of: ["00000 × 00000"], in: sizeLabel)),
            timeLabel.widthAnchor.constraint(
                equalToConstant: Self.width(of: [Self.preparingText, longestTime], in: timeLabel)
            ),
            bytesLabel.widthAnchor.constraint(
                equalToConstant: Self.width(of: ["000.0 MB", "1,000 KB"], in: bytesLabel)
            ),
        ])
        return background
    }

    /// `tint` is drawn into the symbol: a button of a window that is not
    /// key would draw a tinted symbol white.
    private static func give(_ button: NSButton, symbol: String, tint: NSColor?) {
        var configuration = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
        if let tint {
            configuration = configuration.applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = tint == nil
        button.image = image
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
    }

    private static func width(of texts: [String], in label: NSTextField) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: label.font as Any]
        return ceil(texts.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0) + 4
    }

    /// Compact icon toggle for the dark non-activating recording bar: works on
    /// the first click and paints its active state explicitly so it stays
    /// legible in a window that never becomes key.
    final class AudioToggleButton: NSButton {
        private static let activeFill = NSColor(srgbRed: 28 / 255, green: 118 / 255, blue: 207 / 255, alpha: 0.92).cgColor
        private static let inactiveFill = NSColor.white.withAlphaComponent(0.14).cgColor
        private static let inactiveTint = NSColor(white: 1, alpha: 0.78)

        var handler: (() -> Void)?
        var isActive: Bool = false {
            didSet { updateAppearance() }
        }
        var isUnavailable: Bool = false {
            didSet { updateAppearance() }
        }

        private let onSymbol: String
        private let offSymbol: String
        private let onToolTip: String
        private let offToolTip: String

        init(
            onSymbol: String,
            offSymbol: String,
            label: String,
            onToolTip: String,
            offToolTip: String,
            identifier: String
        ) {
            self.onSymbol = onSymbol
            self.offSymbol = offSymbol
            self.onToolTip = onToolTip
            self.offToolTip = offToolTip
            super.init(frame: .zero)
            title = ""
            isBordered = false
            imagePosition = .imageOnly
            setButtonType(.momentaryChange)
            wantsLayer = true
            layer?.cornerRadius = 6
            layer?.cornerCurve = .continuous
            setAccessibilityLabel(label)
            setAccessibilityRole(.checkBox)
            setAccessibilityIdentifier(identifier)
            target = self
            action = #selector(performAction)
            updateAppearance()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("AudioToggleButton is created in code only")
        }

        override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

        override var isEnabled: Bool {
            didSet { alphaValue = isEnabled ? 1 : 0.45 }
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        @objc private func performAction() {
            handler?()
        }

        private func updateAppearance() {
            state = isActive ? .on : .off
            toolTip = isUnavailable
                ? String(localized: "Audio is not available for GIF")
                : (isActive ? onToolTip : offToolTip)
            setAccessibilityValue(isActive ? 1 : 0)
            let symbol = isActive ? onSymbol : offSymbol
            let tint: NSColor = isActive ? .white : Self.inactiveTint
            let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
                .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
            let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibilityLabel())?
                .withSymbolConfiguration(configuration)
            icon?.isTemplate = false
            image = icon
            layer?.backgroundColor = isActive ? Self.activeFill : Self.inactiveFill
        }
    }

    /// Compact MP4 / GIF switch styled for the dark non-activating recording bar.
    final class FormatSegmentedControl: NSView {
        var onSelect: ((RecordingFormat) -> Void)?
        var selectedFormat: RecordingFormat = .mp4 {
            didSet { updateSelection() }
        }
        var isEnabled: Bool = true {
            didSet { updateEnabled() }
        }

        let mp4Button = FormatSegmentButton(format: .mp4)
        let gifButton = FormatSegmentButton(format: .gif)

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = 6
            layer?.cornerCurve = .continuous
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
            setAccessibilityRole(.radioGroup)
            setAccessibilityLabel(String(localized: "Recording format"))
            setAccessibilityIdentifier("recording.format")

            for button in [mp4Button, gifButton] {
                button.translatesAutoresizingMaskIntoConstraints = false
                addSubview(button)
            }
            mp4Button.handler = { [weak self] in self?.onSelect?(.mp4) }
            gifButton.handler = { [weak self] in self?.onSelect?(.gif) }

            NSLayoutConstraint.activate([
                mp4Button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
                mp4Button.topAnchor.constraint(equalTo: topAnchor, constant: 2),
                mp4Button.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
                mp4Button.widthAnchor.constraint(equalToConstant: 36),

                gifButton.leadingAnchor.constraint(equalTo: mp4Button.trailingAnchor, constant: 2),
                gifButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
                gifButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
                gifButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
                gifButton.widthAnchor.constraint(equalToConstant: 32),
            ])
            updateSelection()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("FormatSegmentedControl is created in code only")
        }

        private func updateSelection() {
            mp4Button.isSelected = selectedFormat == .mp4
            gifButton.isSelected = selectedFormat == .gif
        }

        private func updateEnabled() {
            mp4Button.isEnabled = isEnabled
            gifButton.isEnabled = isEnabled
            alphaValue = isEnabled ? 1 : 0.45
        }
    }

    final class FormatSegmentButton: NSButton {
        private static let activeFill = NSColor(srgbRed: 28 / 255, green: 118 / 255, blue: 207 / 255, alpha: 0.92).cgColor
        private static let inactiveTint = NSColor(white: 1, alpha: 0.78)

        let format: RecordingFormat
        var handler: (() -> Void)?
        var isSelected: Bool = false {
            didSet { updateAppearance() }
        }

        init(format: RecordingFormat) {
            self.format = format
            super.init(frame: .zero)
            title = format.label
            isBordered = false
            imagePosition = .noImage
            setButtonType(.momentaryChange)
            wantsLayer = true
            layer?.cornerRadius = 4.5
            layer?.cornerCurve = .continuous
            setAccessibilityRole(.radioButton)
            setAccessibilityLabel(format.label)
            setAccessibilityIdentifier("recording.format.\(format.rawValue)")
            target = self
            action = #selector(performAction)
            updateAppearance()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("FormatSegmentButton is created in code only")
        }

        override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        @objc private func performAction() {
            handler?()
        }

        private func updateAppearance() {
            state = isSelected ? .on : .off
            setAccessibilityValue(isSelected ? 1 : 0)
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            attributedTitle = NSAttributedString(
                string: format.label,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                    .foregroundColor: isSelected ? NSColor.white : Self.inactiveTint,
                    .paragraphStyle: style,
                ]
            )
            layer?.backgroundColor = isSelected ? Self.activeFill : NSColor.clear.cgColor
        }
    }
}
