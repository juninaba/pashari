import AppKit
import SwiftUI

/// Lies over the scroll view, so the magnifier keeps its size at every zoom.
/// Only the editor shows it: Pin, Copy and Save render the picture from the
/// document. The mouse goes through it to the canvas.
final class EyedropperOverlayView: NSView {
    /// Between the pixel and the magnifier.
    private static let gap: CGFloat = 18
    private static let margin: CGFloat = 8

    /// The picture was scrolled or zoomed under the pointer.
    var onViewportChange: (() -> Void)?
    var onWindowResignKey: (() -> Void)?

    let loupe: NSHostingView<EyedropperLoupe>
    private let model: EditorModel
    private weak var canvas: AnnotationCanvasView?
    private var eyedropper: Eyedropper { model.eyedropper }

    init(model: EditorModel, canvas: AnnotationCanvasView) {
        self.model = model
        self.canvas = canvas
        loupe = NSHostingView(rootView: EyedropperLoupe(sample: nil, format: model.eyedropper.format, justCopied: nil))
        super.init(frame: .zero)
        clipsToBounds = true
        loupe.isHidden = true
        addSubview(loupe)
        model.eyedropper.onChange = { [weak self] in self?.refresh() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("EyedropperOverlayView is created in code only")
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self)
        guard let window else { return }
        center.addObserver(
            self, selector: #selector(windowDidResignKey), name: NSWindow.didResignKeyNotification, object: window
        )
        if let clipView = canvas?.enclosingScrollView?.contentView {
            center.addObserver(
                self, selector: #selector(viewportDidChange), name: NSView.boundsDidChangeNotification, object: clipView
            )
        }
    }

    @objc private func windowDidResignKey(_ notification: Notification) {
        onWindowResignKey?()
    }

    @objc private func viewportDidChange(_ notification: Notification) {
        onViewportChange?()
    }

    // MARK: - Following the eyedropper

    func refresh() {
        needsDisplay = true
        guard let canvas, let sample = eyedropper.sample, canvas.visibleRect.intersects(canvasRect(of: sample.pixel)) else {
            loupe.isHidden = true
            return
        }
        loupe.rootView = EyedropperLoupe(sample: sample, format: eyedropper.format, justCopied: eyedropper.justCopied)
        loupe.isHidden = false
        let pixel = convert(canvasRect(of: sample.pixel), from: canvas)
        loupe.frame = Self.loupeFrame(size: loupe.fittingSize, beside: pixel, in: bounds)
    }

    /// Below and to the right of the pixel, or on the other side where there
    /// is no room, so that it never covers what it shows.
    static func loupeFrame(size: CGSize, beside pixel: CGRect, in bounds: CGRect) -> CGRect {
        let area = bounds.insetBy(dx: margin, dy: margin)
        var x = pixel.maxX + gap
        if x + size.width > area.maxX { x = pixel.minX - gap - size.width }
        var y = pixel.maxY + gap
        if y + size.height > area.maxY { y = pixel.minY - gap - size.height }
        return CGRect(
            x: max(min(x, area.maxX - size.width), area.minX).rounded(),
            y: max(min(y, area.maxY - size.height), area.minY).rounded(),
            width: size.width,
            height: size.height
        )
    }

    // MARK: - Coordinates

    /// Pixels of the picture, in the canvas's coordinates.
    func canvasRect(of pixels: CGRect) -> CGRect {
        let scale = model.screenshot.scale
        return pixels.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
    }

    func canvasRect(of pixel: PixelPoint) -> CGRect {
        canvasRect(of: CGRect(pixelsFrom: pixel, to: pixel))
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let canvas, let sample = eyedropper.sample else { return }
        if let area = sample.area {
            stroke(convert(canvasRect(of: area), from: canvas), isDashed: true)
        }
        // Around the pixel whose colour it is, and never too small to see.
        if sample.area == nil || sample.darkestPixel != nil {
            let pixel = convert(canvasRect(of: sample.darkestPixel ?? sample.pixel), from: canvas)
            let growth = max(0, 6 - pixel.width) / 2
            stroke(pixel.insetBy(dx: -growth - 1, dy: -growth - 1), isDashed: false)
        }
    }

    /// White first and the accent colour on top, as around a selected mark.
    private func stroke(_ rect: CGRect, isDashed: Bool) {
        let path = NSBezierPath(rect: rect)
        path.lineWidth = isDashed ? 1.5 : 3
        NSColor.white.setStroke()
        path.stroke()
        path.lineWidth = 1.5
        if isDashed { path.setLineDash([5, 4], count: 2, phase: 0) }
        NSColor.controlAccentColor.setStroke()
        path.stroke()
    }
}
