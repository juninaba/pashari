import AppKit
import Carbon.HIToolbox

/// The mouse and the keyboard while the Pick Color tool is chosen. The
/// canvas hands its events over; what the tool shows is on `overlay`, a view
/// of its own above the canvas, so it is never part of the picture.
final class EyedropperController: NSObject {
    /// A shorter drag, in points on the screen, still counts as a click.
    private static let dragThreshold: CGFloat = 3

    let overlay: EyedropperOverlayView
    private let model: EditorModel
    private weak var canvas: AnnotationCanvasView?

    /// While the mouse button is held down.
    private struct Press {
        let location: CGPoint
        let pixel: PixelPoint
        var didDrag = false
    }
    private var press: Press?

    /// The arrow keys chose the pixel, so scrolling or a pointer resting
    /// elsewhere does not change it.
    private var isPlacedByKeyboard = false

    private var eyedropper: Eyedropper { model.eyedropper }
    private var isActive: Bool { model.tool == .eyedropper && model.canEdit }

    init(model: EditorModel, canvas: AnnotationCanvasView) {
        self.model = model
        self.canvas = canvas
        overlay = EyedropperOverlayView(model: model, canvas: canvas)
        super.init()
        overlay.onViewportChange = { [weak self] in self?.viewportDidChange() }
        overlay.onWindowResignKey = { [weak self] in self?.putAway() }
    }

    // MARK: - Keeping up with the editor

    func toolDidChange() {
        press = nil
        isPlacedByKeyboard = false
        eyedropper.forgetImage()
        guard isActive, let canvas else { return }
        // For the arrow keys and Option.
        canvas.window?.makeFirstResponder(canvas)
        lookUnderPointer()
    }

    func pictureDidChange() {
        press = nil
        isPlacedByKeyboard = false
        eyedropper.forgetImage()
        lookUnderPointer()
    }

    /// Drops a drag without copying, before the picture itself is copied,
    /// saved or closed.
    func cancelDrag() {
        guard press != nil else { return }
        press = nil
        eyedropper.clearArea()
    }

    private func putAway() {
        press = nil
        eyedropper.hide()
    }

    private func viewportDidChange() {
        if !isPlacedByKeyboard, press == nil {
            lookUnderPointer()
        }
        overlay.refresh()
    }

    private func lookUnderPointer() {
        guard isActive, let canvas, let window = canvas.window, window.isKeyWindow else { return }
        let point = canvas.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if canvas.visibleRect.contains(point) {
            eyedropper.look(at: pixel(at: point), darkest: NSEvent.modifierFlags.contains(.option))
        } else {
            eyedropper.hide()
        }
    }

    // MARK: - Mouse

    func mouseMoved(with event: NSEvent) {
        guard isActive else {
            if eyedropper.sample != nil { putAway() }
            return
        }
        isPlacedByKeyboard = false
        eyedropper.look(at: pixel(of: event), darkest: event.modifierFlags.contains(.option))
    }

    func mouseExited() {
        guard press == nil, !isPlacedByKeyboard else { return }
        eyedropper.hide()
    }

    func mouseDown(with event: NSEvent) {
        guard isActive else { return }
        isPlacedByKeyboard = false
        let pixel = pixel(of: event)
        press = Press(location: event.locationInWindow, pixel: pixel)
        eyedropper.look(at: pixel, darkest: event.modifierFlags.contains(.option))
    }

    func mouseDragged(with event: NSEvent) {
        guard isActive, var press else { return }
        if !press.didDrag {
            let distance = hypot(
                event.locationInWindow.x - press.location.x,
                event.locationInWindow.y - press.location.y
            )
            guard distance >= Self.dragThreshold else { return }
            press.didDrag = true
            self.press = press
        }
        eyedropper.extendArea(from: press.pixel, to: pixel(of: event), darkest: event.modifierFlags.contains(.option))
    }

    func mouseUp(with event: NSEvent) {
        guard isActive, press != nil else { return }
        mouseDragged(with: event)
        press = nil
        eyedropper.copy()
        eyedropper.clearArea()
    }

    // MARK: - Keyboard

    func flagsChanged(with event: NSEvent) {
        guard isActive else { return }
        eyedropper.setPicksDarkest(event.modifierFlags.contains(.option))
    }

    /// Returns whether the key was for this tool. ⌘C is not: it copies the
    /// picture, as with every other tool.
    func keyDown(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags
        guard model.canEdit, modifiers.isDisjoint(with: [.command, .control]) else { return false }
        guard model.tool == .eyedropper else {
            guard
                modifiers.isDisjoint(with: [.option, .shift]),
                event.charactersIgnoringModifiers?.lowercased() == "i"
            else { return false }
            // A mark still being drawn is kept, as with ⌘S.
            canvas?.finishEditing()
            model.tool = .eyedropper
            return true
        }

        switch Int(event.keyCode) {
        case kVK_LeftArrow: step(x: -1, y: 0, modifiers)
        case kVK_RightArrow: step(x: 1, y: 0, modifiers)
        case kVK_UpArrow: step(x: 0, y: -1, modifiers)
        case kVK_DownArrow: step(x: 0, y: 1, modifiers)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            guard !event.isARepeat else { return true }
            eyedropper.setPicksDarkest(modifiers.contains(.option))
            eyedropper.copy()
        // The same places on every keyboard, also where digits need Shift.
        case kVK_ANSI_1: eyedropper.format = .hex
        case kVK_ANSI_2: eyedropper.format = .rgb
        case kVK_ANSI_3: eyedropper.format = .hsl
        case kVK_Escape where eyedropper.hasArea:
            press = nil
            eyedropper.clearArea()
        default: return false
        }
        return true
    }

    /// Moves on by one pixel, starting from the middle of what is on show.
    /// Shift marks the pixels passed over.
    private func step(x: Int, y: Int, _ modifiers: NSEvent.ModifierFlags) {
        // The mouse has the pixel while its button is down.
        guard press == nil, let canvas else { return }
        let darkest = modifiers.contains(.option)
        isPlacedByKeyboard = true
        if let current = eyedropper.sample?.pixel {
            let next = PixelPoint(x: current.x + x, y: current.y + y)
            if modifiers.contains(.shift) {
                eyedropper.extendArea(from: current, to: next, darkest: darkest)
            } else {
                eyedropper.look(at: next, darkest: darkest)
            }
        } else {
            let visible = canvas.visibleRect
            eyedropper.look(at: pixel(at: CGPoint(x: visible.midX, y: visible.midY)), darkest: darkest)
        }
        if let sample = eyedropper.sample {
            let margin = 16 / max(canvas.enclosingScrollView?.magnification ?? 1, 0.01)
            canvas.scrollToVisible(overlay.canvasRect(of: sample.pixel).insetBy(dx: -margin, dy: -margin))
        }
    }

    // MARK: - Coordinates

    private func pixel(of event: NSEvent) -> PixelPoint {
        guard let canvas else { return PixelPoint(x: 0, y: 0) }
        return pixel(at: canvas.convert(event.locationInWindow, from: nil))
    }

    /// The canvas has one unit per image point and starts at the crop's
    /// corner, like the picture that is read. Zooming is outside it. A point
    /// past an edge gives the pixel at that edge.
    private func pixel(at point: CGPoint) -> PixelPoint {
        guard let canvas else { return PixelPoint(x: 0, y: 0) }
        let scale = model.screenshot.scale
        let x = min(max(point.x, 0), canvas.bounds.width)
        let y = min(max(point.y, 0), canvas.bounds.height)
        // The far edge belongs to the last pixel; the eyedropper sees to that.
        return PixelPoint(x: Int((x * scale).rounded(.down)), y: Int((y * scale).rounded(.down)))
    }
}
