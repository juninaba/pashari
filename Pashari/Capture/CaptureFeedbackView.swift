import AppKit

final class CaptureFeedbackView: NSVisualEffectView {
    static let duration: Duration = .seconds(2)

    init(message: String) {
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.sizeToFit()
        label.setFrameOrigin(CGPoint(x: 16, y: 8))
        label.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        super.init(frame: CGRect(x: 0, y: 0, width: label.frame.width + 32, height: label.frame.height + 16))

        appearance = NSAppearance(named: .darkAqua)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true

        addSubview(label)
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
