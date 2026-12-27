import AppKit

final class CaptureFeedbackView: NSVisualEffectView {
    init(message: String) {
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.sizeToFit()
        label.setFrameOrigin(CGPoint(x: 16, y: 8))
        label.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        super.init(frame: CGRect(x: 0, y: 0, width: label.frame.width + 32, height: label.frame.height + 16))
        addSubview(label)
        setUpAppearance()
    }

    /// Shows where a link leads, with a button that opens it.
    init(message: String, link: URL, onOpen: @escaping () -> Void) {
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.sizeToFit()

        // `absoluteString` spells out look-alike letters in a host as xn--.
        let address = NSTextField(wrappingLabelWithString: link.absoluteString)
        address.font = .systemFont(ofSize: 12)
        address.textColor = .secondaryLabelColor
        address.isSelectable = false
        address.lineBreakMode = .byCharWrapping
        address.maximumNumberOfLines = 3
        address.cell?.truncatesLastVisibleLine = true
        // `intrinsicContentSize` is a little too narrow here and cuts off the end.
        address.setFrameSize(address.sizeThatFits(CGSize(width: 360, height: CGFloat.greatestFiniteMagnitude)))

        let button = PanelButton(title: String(localized: "Open"))
        button.handler = onOpen
        button.sizeToFit()

        let textWidth = max(label.frame.width, address.frame.width)
        let height = label.frame.height + 2 + address.frame.height + 20
        address.setFrameOrigin(CGPoint(x: 16, y: 10))
        label.setFrameOrigin(CGPoint(x: 16, y: address.frame.maxY + 2))
        button.setFrameOrigin(CGPoint(x: 16 + textWidth + 16, y: (height - button.frame.height) / 2))
        super.init(frame: CGRect(x: 0, y: 0, width: button.frame.maxX + 12, height: height))
        [label, address, button].forEach(addSubview)
        setUpAppearance()
    }

    private func setUpAppearance() {
        appearance = NSAppearance(named: .darkAqua)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
    }

    func cover(_ rect: CGRect) {
        frame = rect
        layer?.borderColor = CGColor(gray: 1, alpha: 0.18)
        layer?.borderWidth = 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CaptureFeedbackView is created in code only")
    }
}
