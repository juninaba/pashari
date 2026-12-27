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
        let start: CGPoint
        let pixel: PixelPoint
        var didDrag = false
        /// Where the pointer is now, in the window.
        var location: CGPoint
        var picksDarkest: Bool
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
        // Nothing to forget on the way in: letting go of a selected mark may
        // just have rendered the picture.
        guard model.tool == .eyedropper else { return eyedropper.forgetImage() }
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
        if let press {
            if press.didDrag { extendArea(of: press) }
        } else if !isPlacedByKeyboard {
            lookUnderPointer()
        }
        overlay.refresh()
    }

    private func lookUnderPointer() {
        guard isActive, let canvas, let window = canvas.window, window.isKeyWindow else { return }
        let point = canvas.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if canvas.visibleRect.contains(point) {
            eyedropper.look(at: pixel(atCanvasPoint: point), darkest: NSEvent.modifierFlags.contains(.option))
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
        eyedropper.look(at: pixel(at: event.locationInWindow), darkest: event.modifierFlags.contains(.option))
    }

    func mouseExited() {
        guard press == nil, !isPlacedByKeyboard else { return }
        eyedropper.hide()
    }

    func mouseDown(with event: NSEvent) {
        guard isActive else { return }
        isPlacedByKeyboard = false
        let pixel = pixel(at: event.locationInWindow)
        let darkest = event.modifierFlags.contains(.option)
        press = Press(
            start: event.locationInWindow, pixel: pixel, location: event.locationInWindow, picksDarkest: darkest
        )
        eyedropper.look(at: pixel, darkest: darkest)
    }

    func mouseDragged(with event: NSEvent) {
        guard isActive, var press else { return }
        press.location = event.locationInWindow
        press.picksDarkest = event.modifierFlags.contains(.option)
        if hypot(press.location.x - press.start.x, press.location.y - press.start.y) >= Self.dragThreshold {
            press.didDrag = true
        }
        self.press = press
        if press.didDrag { extendArea(of: press) }
    }

    private func extendArea(of press: Press) {
        eyedropper.extendArea(from: press.pixel, to: pixel(at: press.location), darkest: press.picksDarkest)
    }

    func mouseUp(with event: NSEvent) {
        guard isActive, !isPlacedByKeyboard else { return }
        // Escape may have ended the press before the button was let go.
        if press != nil {
            mouseDragged(with: event)
            press = nil
            eyedropper.copy()
        }
        // Put away already when the window went to the back during the press.
        guard eyedropper.sample != nil else { return }
        if let canvas, canvas.visibleRect.contains(canvas.convert(event.locationInWindow, from: nil)) {
            eyedropper.look(at: pixel(at: event.locationInWindow), darkest: event.modifierFlags.contains(.option))
        } else {
            // The pointer left the picture during the drag.
            eyedropper.hide()
        }
    }

    // MARK: - Keyboard

    func flagsChanged(with event: NSEvent) {
        guard isActive else { return }
        let darkest = event.modifierFlags.contains(.option)
        press?.picksDarkest = darkest
        eyedropper.setPicksDarkest(darkest)
    }

    /// Returns whether the key was for this tool. ⌘C is not: it copies the
    /// picture, as with every other tool.
    func keyDown(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags
        guard model.canEdit, modifiers.isDisjoint(with: [.command, .control]) else { return false }
        if modifiers.isDisjoint(with: [.option, .shift]), event.charactersIgnoringModifiers?.lowercased() == "i" {
            // Taken while the tool is chosen too: a held key would beep.
            if model.tool != .eyedropper {
                // A mark still being drawn is kept, as with ⌘S.
                canvas?.finishEditing()
                model.tool = .eyedropper
            }
            return true
        }
        guard model.tool == .eyedropper else { return false }

        switch Int(event.keyCode) {
        case kVK_LeftArrow: step(x: -1, y: 0, modifiers)
        case kVK_RightArrow: step(x: 1, y: 0, modifiers)
        case kVK_UpArrow: step(x: 0, y: -1, modifiers)
        case kVK_DownArrow: step(x: 0, y: 1, modifiers)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            // During a press, letting go of the button copies.
            guard !event.isARepeat, press == nil else { return true }
            eyedropper.setPicksDarkest(modifiers.contains(.option))
            eyedropper.copy()
        // The same places on every keyboard, also where digits need Shift.
        case kVK_ANSI_1: eyedropper.format = .hex
        case kVK_ANSI_2: eyedropper.format = .rgb
        case kVK_ANSI_3: eyedropper.format = .hsl
        case kVK_Escape where eyedropper.hasArea || press != nil:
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
            eyedropper.look(at: pixel(atCanvasPoint: CGPoint(x: visible.midX, y: visible.midY)), darkest: darkest)
        }
        if let sample = eyedropper.sample {
            let margin = 16 / max(canvas.enclosingScrollView?.magnification ?? 1, 0.01)
            canvas.scrollToVisible(overlay.canvasRect(of: sample.pixel).insetBy(dx: -margin, dy: -margin))
            eyedropper.announceSample()
        }
    }

    // MARK: - Coordinates

    private func pixel(at locationInWindow: CGPoint) -> PixelPoint {
        guard let canvas else { return PixelPoint(x: 0, y: 0) }
        return pixel(atCanvasPoint: canvas.convert(locationInWindow, from: nil))
    }

    /// The canvas has one unit per image point and starts at the crop's
    /// corner, like the picture that is read. Zooming is outside it. A point
    /// past an edge gives the pixel at that edge.
    private func pixel(atCanvasPoint point: CGPoint) -> PixelPoint {
        guard let canvas else { return PixelPoint(x: 0, y: 0) }
        let scale = model.screenshot.scale
        let x = min(max(point.x, 0), canvas.bounds.width)
        let y = min(max(point.y, 0), canvas.bounds.height)
        // The far edge belongs to the last pixel; the eyedropper sees to that.
        return PixelPoint(x: Int((x * scale).rounded(.down)), y: Int((y * scale).rounded(.down)))
    }
}
