import AppKit

final class RecordedAreaOverlayView: NSView {
    let area: CGRect

    init(frame: CGRect, area: CGRect) {
        self.area = area
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("RecordedAreaOverlayView is created in code only")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        context.setFillColor(NSColor.black.withAlphaComponent(0.2).cgColor)
        context.addRect(bounds)
        context.addRect(area)
        context.fillPath(using: .evenOdd)

        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineWidth(2)
        context.stroke(area.insetBy(dx: -1, dy: -1))
    }
}
