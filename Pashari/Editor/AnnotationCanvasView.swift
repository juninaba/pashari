import AppKit
import Carbon.HIToolbox

/// The view is exactly as large as the visible part of the image, one view
/// unit per image point. Zooming is done by the scroll view around it.
final class AnnotationCanvasView: NSView, NSTextViewDelegate {
    private let model: EditorModel

    /// Return was pressed while choosing the subjects to keep.
    var onKeepSubjects: (() -> Void)?

    private(set) lazy var eyedropper = EyedropperController(model: model, canvas: self)

    private var draft: Annotation?
    private var cropDraft: CGRect?
    private var dragStart: CGPoint?

    /// While the selected annotation is being dragged: where the drag began,
    /// and how far it has gone. The document is only changed when the mouse
    /// is released, so a whole drag is one undo step.
    private var moveStart: CGPoint?
    private var moveOffset = CGSize.zero

    /// The press on the text or number placed last could still be a click,
    /// which places the next one there.
    private var isPossiblyClick = false
    /// How far the pointer may slip during a click, on screen.
    private static let clickSlop: CGFloat = 3

    /// The frame around a pen stroke only shows after a pause. While someone
    /// is writing, it would blink around every stroke.
    static let penFrameDelay: Duration = .milliseconds(700)
    private var penFrameTask: Task<Void, Never>? {
        didSet { oldValue?.cancel() }
    }

    /// While one of the selected annotation's resize handles is being dragged.
    private struct ResizeDrag {
        let original: Annotation
        let handle: Annotation.Handle
        let handleOrigin: CGPoint
        let pressPoint: CGPoint
        var lastPoint: CGPoint
        var didDrag = false
        var current: Annotation
    }
    private var activeResize: ResizeDrag?

    /// The view the user is typing into with the text tool (or while
    /// re-editing an existing text mark), and where the text will go (in
    /// image points).
    private var textView: NSTextView?
    private var textOrigin: CGPoint?
    private weak var observedUndoManager: UndoManager?

    private weak var observedClipView: NSClipView?
    private var lastZoomScale: CGFloat = 1

    init(model: EditorModel) {
        self.model = model
        super.init(frame: CGRect(origin: .zero, size: model.visibleRect.size))
        clipsToBounds = true
        model.onDocumentChange = { [weak self] in self?.documentDidChange() }
        model.onRevealRedaction = { [weak self] in self?.revealRedaction($0) }
        model.onToolChange = { [weak self] in self?.toolDidChange() }
        model.onStyleChange = { [weak self] in self?.applyTextStyle() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AnnotationCanvasView is created in code only")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var zoomScale: CGFloat {
        max(enclosingScrollView?.magnification ?? 1, 0.01)
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        observeZoomChanges()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeZoomChanges()
    }

    // MARK: - Keeping up with the model

    private func documentDidChange() {
        setFrameSize(model.visibleRect.size)
        needsDisplay = true
        updateCursorForCurrentPointer()
        eyedropper.pictureDidChange()
    }

    private func revealRedaction(_ box: CGRect) {
        let crop = model.visibleRect
        let local = box.offsetBy(dx: -crop.minX, dy: -crop.minY)
        scrollToVisible(local.insetBy(dx: -16 / zoomScale, dy: -16 / zoomScale))
    }

    private func toolDidChange() {
        commitText()
        // The select tool shows a selected mark differently. macOS 26 notices
        // that by itself, earlier versions do not.
        needsDisplay = true
        updateCursorForCurrentPointer()
        eyedropper.toolDidChange()
    }

    private func observeZoomChanges() {
        let clipView = enclosingScrollView?.contentView
        guard clipView !== observedClipView else { return }
        if let observedClipView {
            NotificationCenter.default.removeObserver(
                self,
                name: NSView.boundsDidChangeNotification,
                object: observedClipView
            )
        }
        observedClipView = clipView
        lastZoomScale = zoomScale
        if let clipView {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(clipViewBoundsDidChange),
                name: NSView.boundsDidChangeNotification,
                object: clipView
            )
        }
    }

    @objc private func clipViewBoundsDidChange(_ notification: Notification) {
        let scale = zoomScale
        guard scale != lastZoomScale else { return }
        lastZoomScale = scale
        needsDisplay = true
        updateCursorForCurrentPointer()
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let visible = model.visibleRect

        context.saveGState()
        // From here on, coordinates are image points: the visible part's
        // top-left corner sits at the view's top-left corner.
        context.translateBy(x: -visible.minX, y: -visible.minY)
        // Since macOS 14 a view may draw outside its own bounds unless it
        // says otherwise. Without this, the cropped-away parts of the image
        // would spill out around the canvas.
        context.clip(to: visible)
        if model.screenshot.isCutout {
            Self.transparencyGrid.setFill()
            visible.fill()
        }

        var annotations: [Annotation] = []
        annotations.reserveCapacity(model.document.annotations.count + (draft == nil ? 0 : 1))
        for annotation in model.document.annotations {
            if annotation.id == model.editingTextID {
                continue
            }
            if let activeResize, annotation.id == activeResize.original.id {
                // A resize too small to keep is not shown, as for a new mark.
                annotations.append(Self.isLargeEnough(activeResize.current.shape) ? activeResize.current : annotation)
            } else if annotation.id == model.selectedID, moveOffset != .zero {
                annotations.append(annotation.translated(by: moveOffset))
            } else {
                annotations.append(annotation)
            }
        }
        // A mark too small to keep is not shown either. Letting go would
        // drop it, and so would copying or saving in the middle of the drag.
        if let draft, Self.isLargeEnough(draft.shape) {
            annotations.append(draft)
        }
        AnnotationRenderer.draw(
            annotations,
            over: model.screenshot,
            blurredImage: model.blurredImage(for: annotations),
            in: context
        )

        if let review = model.redactionReview {
            drawRedactionReview(review, in: context)
        } else if let review = model.subjectReview {
            drawSubjectReview(review, in: context)
        } else if model.editingTextID == nil,
                  let selected = annotations.first(where: { $0.id == model.selectedID })
        {
            if model.tool == .select {
                drawSelection(for: selected, in: context)
            } else {
                drawGrips(of: selected, in: context)
            }
        }

        if let cropDraft {
            context.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
            context.addRect(visible)
            context.addRect(cropDraft)
            context.fillPath(using: .evenOdd)
            context.setStrokeColor(NSColor.white.cgColor)
            context.setLineWidth(1 / zoomScale)
            context.stroke(cropDraft)
        }
        context.restoreGState()
    }

    /// Only the preview shows the grid. The exported pixels stay transparent.
    private static let transparencyGrid = NSColor(patternImage: NSImage(
        size: CGSize(width: 16, height: 16), flipped: false
    ) { rect in
        NSColor(white: 0.95, alpha: 1).setFill()
        rect.fill()
        NSColor(white: 0.84, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: 8, height: 8).fill()
        CGRect(x: 8, y: 8, width: 8, height: 8).fill()
        return true
    })

    private func drawRedactionReview(_ review: RedactionReview, in context: CGContext) {
        let unit = 1 / zoomScale
        context.saveGState()
        for (index, box) in review.boxes.enumerated() {
            let selected = review.selected.contains(index)
            if selected {
                context.setFillColor(NSColor.systemBlue.withAlphaComponent(0.25).cgColor)
                context.fill(box)
            }
            drawCandidateOutline(CGPath(rect: box, transform: nil), selected: selected, in: context)
        }
        if let current = review.currentBox {
            drawSelectionOutline(frame: current.insetBy(dx: -4 * unit, dy: -4 * unit), scale: zoomScale, in: context)
        }
        context.restoreGState()
    }

    /// What will be removed is dimmed, as around a crop. The outlines look
    /// like Smart Redaction's.
    private func drawSubjectReview(_ review: SubjectReview, in context: CGContext) {
        let kept = review.outlines.indices.filter { review.selected.contains($0) }.map { review.outlines[$0] }
        context.saveGState()
        context.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        context.addRect(model.visibleRect)
        for outline in kept { context.addPath(outline) }
        context.fillPath(using: .evenOdd)
        for (index, outline) in review.outlines.enumerated() {
            drawCandidateOutline(outline, selected: review.selected.contains(index), in: context)
        }
        let unit = 1 / zoomScale
        drawSelectionOutline(frame: review.currentBox.insetBy(dx: -4 * unit, dy: -4 * unit), scale: zoomScale, in: context)
        context.restoreGState()
    }

    /// Solid blue when picked, dashed grey when not.
    private func drawCandidateOutline(_ outline: CGPath, selected: Bool, in context: CGContext) {
        let unit = 1 / zoomScale
        context.saveGState()
        context.setLineWidth(3 * unit)
        context.setStrokeColor(NSColor.white.cgColor)
        context.addPath(outline)
        context.strokePath()
        context.setLineWidth(2 * unit)
        context.setStrokeColor((selected ? NSColor.systemBlue : NSColor.systemGray).cgColor)
        if !selected { context.setLineDash(phase: 0, lengths: [4 * unit, 3 * unit]) }
        context.addPath(outline)
        context.strokePath()
        context.restoreGState()
    }

    private func drawSelection(for annotation: Annotation, in context: CGContext) {
        let scale = zoomScale
        switch annotation.shape {
        case .rectangle(let rect), .ellipse(let rect), .blur(let rect), .redaction(let rect):
            drawSelectionOutline(frame: rect, scale: scale, in: context)
        case .arrow, .line:
            break
        case .pen, .text, .counter:
            drawSelectionOutline(frame: annotation.bounds.insetBy(dx: -4 / scale, dy: -4 / scale), scale: scale, in: context)
        }

        let handles = annotation.handles(magnification: scale)
        if !handles.isEmpty {
            drawHandles(handles.map(\.point), scale: scale, in: context)
        }
    }

    /// While drawing, the mark just drawn is selected. A dashed line along a
    /// box would hide how it turned out, so its dots alone show that.
    private func drawGrips(of annotation: Annotation, in context: CGContext) {
        if case .pen = annotation.shape, penFrameTask != nil { return }
        let scale = zoomScale
        let grips = annotation.grips(magnification: scale, within: model.visibleRect)
        if grips.isEmpty {
            drawSelectionOutline(frame: annotation.bounds.insetBy(dx: -4 / scale, dy: -4 / scale), scale: scale, in: context)
        }
        for (grip, point) in grips {
            drawHandles([point], diameter: Annotation.gripDiameter, filled: grip == .move, scale: scale, in: context)
        }
    }

    /// A dashed frame around the selected annotation. Drawn in white first
    /// and the accent colour on top, so it shows on any background.
    private func drawSelectionOutline(frame: CGRect, scale: CGFloat, in context: CGContext) {
        context.saveGState()
        context.setLineWidth(1.5 / scale)
        context.setStrokeColor(NSColor.white.cgColor)
        context.stroke(frame)
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineDash(phase: 0, lengths: [5 / scale, 4 / scale])
        context.stroke(frame)
        context.restoreGState()
    }

    /// `filled` ones move the mark, the others one of its ends.
    private func drawHandles(
        _ points: [CGPoint],
        diameter: CGFloat = Annotation.handleDiameter,
        filled: Bool = false,
        scale: CGFloat,
        in context: CGContext
    ) {
        let diameter = diameter / scale
        let accent = NSColor.controlAccentColor.cgColor
        context.saveGState()
        context.setLineWidth(Annotation.handleLineWidth / scale)
        for point in points {
            let circle = CGRect(
                x: point.x - diameter / 2,
                y: point.y - diameter / 2,
                width: diameter,
                height: diameter
            )
            context.setFillColor(filled ? accent : NSColor.white.cgColor)
            context.fillEllipse(in: circle)
            context.setStrokeColor(filled ? NSColor.white.cgColor : accent)
            context.strokeEllipse(in: circle)
        }
        context.restoreGState()
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        guard !model.isBusy else { return }
        if textView != nil {
            commitText()
            if model.tool == .text { return }
        }
        window?.makeFirstResponder(self)

        let point = imagePoint(of: event)
        if model.redactionReview != nil {
            model.redactionReview?.toggle(at: point)
            return
        }
        if model.subjectReview != nil {
            model.subjectReview?.toggle(at: point)
            return
        }
        if model.tool != .select {
            if pickUpDrawnMark(at: point, with: event) {
                updateCursor(at: point)
                return
            }
            model.deselect()
        }
        switch model.tool {
        case .select:
            if let selected = model.selectedAnnotation,
               let handle = selected.handle(at: point, magnification: zoomScale),
               beginResize(of: selected, by: handle, with: event)
            {
                updateCursor(at: point)
                return
            }
            if model.select(at: point) {
                if event.clickCount == 2,
                   let selected = model.selectedAnnotation,
                   case .text(let string, let origin) = selected.shape
                {
                    beginText(at: origin, initialText: string, editingID: selected.id, clickPoint: point)
                } else {
                    moveStart = point
                }
            }
        case .text, .counter:
            place(at: point)
        case .pen:
            draft = makeDraft(.pen([point]))
        case .arrow, .line, .rectangle, .ellipse, .blur, .redact, .crop:
            dragStart = point
        case .eyedropper:
            eyedropper.mouseDown(with: event)
        }
    }

    /// Takes hold of the mark just drawn, when the press is on one of its
    /// dots or on the text or number itself. Any other press draws.
    private func pickUpDrawnMark(at point: CGPoint, with event: NSEvent) -> Bool {
        guard let mark = model.selectedAnnotation else { return false }
        switch mark.grip(at: point, magnification: zoomScale, within: model.visibleRect) {
        case .move:
            moveStart = point
            return true
        case .resize(let handle):
            return beginResize(of: mark, by: handle, with: event)
        case nil:
            guard mark.isInside(point) else { return false }
            // These tools work by clicking, so a drag can only mean the mark
            // that is there. A click still places the next one.
            moveStart = point
            isPossiblyClick = true
            return true
        }
    }

    private func beginResize(of mark: Annotation, by handle: Annotation.Handle, with event: NSEvent) -> Bool {
        guard let origin = mark.handles(magnification: zoomScale).first(where: { $0.handle == handle })?.point else {
            return false
        }
        let pressPoint = unclampedImagePoint(of: event)
        activeResize = ResizeDrag(
            original: mark,
            handle: handle,
            handleOrigin: origin,
            pressPoint: pressPoint,
            lastPoint: pressPoint,
            current: mark
        )
        return true
    }

    /// What a click does with the text and number tools.
    private func place(at point: CGPoint) {
        switch model.tool {
        case .text: beginText(at: point)
        case .counter: model.add(.counter(model.document.nextCounterNumber, center: point), selecting: true)
        default: break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if model.tool == .eyedropper {
            eyedropper.mouseDragged(with: event)
            return
        }
        let point = imagePoint(of: event)

        if case .pen(let points) = draft?.shape {
            draft?.shape = .pen(points + [point])
        } else if activeResize != nil {
            activeResize?.didDrag = true
            updateResize(to: unclampedImagePoint(of: event), constrained: event.modifierFlags.contains(.shift))
        } else if let moveStart {
            // Where the pointer really is: the mark stops at the edge.
            let pointer = unclampedImagePoint(of: event)
            if isPossiblyClick, hypot(pointer.x - moveStart.x, pointer.y - moveStart.y) * zoomScale < Self.clickSlop {
                return
            }
            isPossiblyClick = false
            moveOffset = CGSize(width: point.x - moveStart.x, height: point.y - moveStart.y)
        } else if let dragStart {
            if model.tool == .crop {
                cropDraft = CGRect(corner: dragStart, oppositeCorner: point)
            } else {
                let end = event.modifierFlags.contains(.shift)
                    ? model.tool.constrainedEnd(from: dragStart, to: point, within: model.visibleRect)
                    : point
                if let shape = model.tool.shape(from: dragStart, to: end) {
                    draft = makeDraft(shape)
                }
            }
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        eyedropper.mouseUp(with: event)
        if let resize = activeResize, resize.didDrag {
            updateResize(to: unclampedImagePoint(of: event), constrained: event.modifierFlags.contains(.shift))
        }
        // The last bit of the way can come with the release.
        if isPossiblyClick { mouseDragged(with: event) }
        let clickPoint = isPossiblyClick ? moveStart : nil
        finishDrag()
        if let clickPoint {
            model.deselect()
            place(at: clickPoint)
        }

        let viewPoint = convert(event.locationInWindow, from: nil)
        if visibleRect.contains(viewPoint) {
            updateCursor(at: imagePoint(of: event))
        } else if window?.isKeyWindow == true {
            NSCursor.arrow.set()
        }
    }

    /// Puts what is being drawn, moved, resized or cropped into the document.
    private func finishDrag() {
        let finishedResize = activeResize
        let finishedMove = moveStart != nil ? moveOffset : nil
        let finishedCrop = cropDraft
        let finishedDraft = draft

        draft = nil
        cropDraft = nil
        dragStart = nil
        moveStart = nil
        moveOffset = .zero
        isPossiblyClick = false
        activeResize = nil

        if let finishedResize, finishedResize.didDrag {
            if Self.isLargeEnough(finishedResize.current.shape) {
                model.updateSelectedShape(finishedResize.current.shape)
            }
        } else if let finishedMove {
            model.moveSelected(by: finishedMove)
        } else if let finishedCrop {
            // Ignore a crop too small to be meant.
            if finishedCrop.width >= 8, finishedCrop.height >= 8 {
                model.crop(to: finishedCrop)
            }
        } else if let finishedDraft, Self.isLargeEnough(finishedDraft.shape) {
            if case .pen = finishedDraft.shape { delayPenFrame() }
            model.add(finishedDraft.shape, selecting: true)
        }

        needsDisplay = true
    }

    private func delayPenFrame() {
        penFrameTask = Task { [weak self] in
            try? await Task.sleep(for: Self.penFrameDelay)
            guard !Task.isCancelled else { return }
            self?.showPenFrame()
        }
    }

    private func showPenFrame() {
        penFrameTask = nil
        needsDisplay = true
    }

    private func updateResize(to rawPoint: CGPoint, constrained: Bool) {
        guard var resize = activeResize else { return }
        resize.lastPoint = rawPoint
        let target = CGPoint(
            x: resize.handleOrigin.x + (rawPoint.x - resize.pressPoint.x),
            y: resize.handleOrigin.y + (rawPoint.y - resize.pressPoint.y)
        )
        resize.current = resize.original.resized(
            dragging: resize.handle,
            to: target,
            constrained: constrained,
            within: model.visibleRect
        )
        activeResize = resize
    }

    private func makeDraft(_ shape: Annotation.Shape) -> Annotation {
        Annotation(shape: shape, color: model.color, size: model.size)
    }

    /// The event's position in image points, without clamping to the visible part.
    private func unclampedImagePoint(of event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        let visible = model.visibleRect
        return CGPoint(x: point.x + visible.minX, y: point.y + visible.minY)
    }

    /// The event's position in image points, kept inside the visible part.
    private func imagePoint(of event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        let visible = model.visibleRect
        return CGPoint(
            x: min(max(point.x, 0), visible.width) + visible.minX,
            y: min(max(point.y, 0), visible.height) + visible.minY
        )
    }

    /// Whether a finished drag is big enough to keep. A click that barely
    /// moved would otherwise leave an invisible speck behind.
    static func isLargeEnough(_ shape: Annotation.Shape) -> Bool {
        switch shape {
        case .arrow(let from, let to), .line(let from, let to):
            hypot(to.x - from.x, to.y - from.y) >= 3
        case .rectangle(let rect), .ellipse(let rect), .blur(let rect), .redaction(let rect):
            rect.width >= 3 && rect.height >= 3
        case .pen(let points):
            points.count >= 2
        case .text, .counter:
            true
        }
    }

    // MARK: - Keyboard

    // Edit > Undo and Redo in the hidden main menu (⌘Z, ⇧⌘Z; see MainMenu)
    // arrive here while the canvas, or the text being typed on it, has
    // keyboard focus. Further out, the window would take them, but the
    // window only knows how to undo typing.

    @objc func undo(_ sender: Any?) {
        if let typingUndo = textView?.undoManager {
            if typingUndo.canUndo {
                typingUndo.undo()
                applyTextStyle()
            }
            syncTypingUndoState()
        } else {
            changeHistory(model.undo)
        }
    }

    @objc func redo(_ sender: Any?) {
        if let typingUndo = textView?.undoManager {
            if typingUndo.canRedo {
                typingUndo.redo()
                applyTextStyle()
            }
            syncTypingUndoState()
        } else {
            changeHistory(model.redo)
        }
    }

    private func changeHistory(_ change: () -> Void) {
        cancelDrag()
        let wasCutout = model.screenshot.isCutout
        let origin = model.visibleRect.origin
        change()

        // A cutout starts at (0, 0) even when the original was cropped.
        // Keep an unfinished stroke under the pointer across that change.
        guard model.screenshot.isCutout != wasCutout else { return }
        let dx = model.visibleRect.minX - origin.x
        let dy = model.visibleRect.minY - origin.y
        dragStart?.x += dx
        dragStart?.y += dy
        draft = draft?.translated(by: CGSize(width: dx, height: dy))
        cropDraft = cropDraft?.offsetBy(dx: dx, dy: dy)
    }

    override func flagsChanged(with event: NSEvent) {
        if let resize = activeResize, resize.didDrag {
            updateResize(to: resize.lastPoint, constrained: event.modifierFlags.contains(.shift))
            needsDisplay = true
        }
        eyedropper.flagsChanged(with: event)
        super.flagsChanged(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if model.redactionReview != nil {
            switch Int(event.keyCode) {
            case kVK_Escape: model.cancelSmartRedaction()
            case kVK_LeftArrow: model.redactionReview?.advance(by: -1)
            case kVK_RightArrow: model.redactionReview?.advance(by: 1)
            case kVK_Space: model.redactionReview?.toggleCurrent()
            case kVK_Return:
                if model.redactionReview?.message != nil {
                    model.cancelSmartRedaction()
                } else {
                    model.applySmartRedaction()
                }
            default: super.keyDown(with: event)
            }
            return
        }
        if model.subjectReview != nil {
            switch Int(event.keyCode) {
            case kVK_Escape: model.subjectReview = nil
            case kVK_LeftArrow: model.subjectReview?.advance(by: -1)
            case kVK_RightArrow: model.subjectReview?.advance(by: 1)
            case kVK_Space: model.subjectReview?.toggleCurrent()
            case kVK_Return: onKeepSubjects?()
            default: super.keyDown(with: event)
            }
            return
        }
        if chooseTool(with: event) || eyedropper.keyDown(with: event) || nudge(with: event) { return }
        switch Int(event.keyCode) {
        case kVK_Delete, kVK_ForwardDelete:
            cancelDrag()
            model.deleteSelected()
        case kVK_Escape:
            if activeResize != nil || moveStart != nil {
                cancelDrag()
            } else {
                model.deselect()
            }
        default:
            super.keyDown(with: event)
        }
    }

    /// Returns whether the key was a tool's. ⌘C is not: it copies the picture,
    /// whatever the tool. Text being typed has the keyboard to itself.
    private func chooseTool(with event: NSEvent) -> Bool {
        guard model.canEdit, event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]),
              let tool = KeyLetter.letter(of: event).flatMap(EditorTool.init(key:))
        else { return false }
        // Taken while the tool is chosen too: a held key would beep.
        if model.tool != tool {
            // A mark still being drawn is kept, as with ⌘S.
            finishEditing()
            model.tool = tool
        }
        return true
    }

    /// Moves the selected mark by one image point, or by ten with Shift.
    /// Returns whether the key was for that.
    private func nudge(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags
        guard model.canEdit, model.selectedAnnotation != nil,
              modifiers.isDisjoint(with: [.command, .control, .option])
        else { return false }
        let step: CGFloat = modifiers.contains(.shift) ? 10 : 1
        let offset: CGSize
        switch Int(event.keyCode) {
        case kVK_LeftArrow: offset = CGSize(width: -step, height: 0)
        case kVK_RightArrow: offset = CGSize(width: step, height: 0)
        case kVK_UpArrow: offset = CGSize(width: 0, height: -step)
        case kVK_DownArrow: offset = CGSize(width: 0, height: step)
        default: return false
        }
        // Also when nothing moves now: the repeats of this press may.
        if !event.isARepeat { model.beginNudge() }
        // The mouse has the mark while its button is down.
        guard activeResize == nil, moveStart == nil else { return true }
        showPenFrame()
        model.nudgeSelected(by: offset)
        return true
    }

    private func cancelDrag() {
        guard activeResize != nil || moveStart != nil else { return }
        activeResize = nil
        moveStart = nil
        moveOffset = .zero
        isPossiblyClick = false
        needsDisplay = true
        updateCursorForCurrentPointer()
    }

    // MARK: - Text tool

    private func beginText(
        at point: CGPoint,
        initialText: String = "",
        editingID: UUID? = nil,
        clickPoint: CGPoint? = nil
    ) {
        let visible = model.visibleRect

        let textView = NSTextView(
            frame: CGRect(origin: CGPoint(x: point.x - visible.minX, y: point.y - visible.minY), size: .zero)
        )
        textView.delegate = self
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        // Type exactly what the user types: no curly quotes, no autocorrect.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false

        // No padding around the text, so the first character sits exactly
        // where the finished text will be drawn.
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0

        // Never wrap: lines break only where the user presses Return. The
        // text is laid out in an area of unlimited size, and the view itself
        // is resized to fit after every edit (see `fitTextViewToText`).
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = CGSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false

        if let editingID {
            model.beginEditingText(id: editingID)
        }

        addSubview(textView)
        self.textView = textView
        textOrigin = point
        if !initialText.isEmpty {
            textView.string = initialText
        }
        applyTextStyle()
        window?.makeFirstResponder(textView)
        if !initialText.isEmpty {
            let caretIndex: Int
            if let clickPoint {
                let local = CGPoint(x: clickPoint.x - point.x, y: clickPoint.y - point.y)
                caretIndex = visibleCaretIndex(in: textView, at: local, textOrigin: point)
            } else {
                caretIndex = (initialText as NSString).length
            }
            textView.setSelectedRange(NSRange(location: caretIndex, length: 0))
        }
        textView.undoManager?.removeAllActions()
        observeTypingUndo(for: textView)
        syncTypingUndoState()
    }

    /// Insertion index near `localPoint` whose caret stays within the visible
    /// cropped canvas. When a character straddles a crop edge, AppKit can round
    /// to the hidden side; snap back to the nearest visible grapheme boundary
    /// on the same line.
    ///
    /// Visibility is judged with the layout manager's line-fragment insertion
    /// points, which is where NSTextView draws its caret. `firstRect` is not:
    /// inside a ligature (Arabic lam-alef) it reports the ligature's edge, and
    /// at the end of a right-to-left line it reports the line's start.
    private func visibleCaretIndex(
        in textView: NSTextView,
        at localPoint: CGPoint,
        textOrigin: CGPoint
    ) -> Int {
        let initial = textView.characterIndexForInsertion(at: localPoint)
        guard let layoutManager = textView.layoutManager else { return initial }
        let string = textView.string as NSString
        let length = string.length
        guard length > 0 else { return initial }

        func boundaryIndex(for index: Int) -> Int {
            guard index < length else { return length }
            return string.rangeOfComposedCharacterSequence(at: index).location
        }

        let fallback = boundaryIndex(for: initial)
        let queryIndex = min(initial, length - 1)
        let count = layoutManager.getLineFragmentInsertionPoints(
            forCharacterAt: queryIndex,
            alternatePositions: false,
            inDisplayOrder: true,
            positions: nil,
            characterIndexes: nil
        )
        guard count > 0 else { return fallback }

        var positions = [CGFloat](repeating: 0, count: count)
        var indexes = [Int](repeating: 0, count: count)
        let actual = layoutManager.getLineFragmentInsertionPoints(
            forCharacterAt: queryIndex,
            alternatePositions: false,
            inDisplayOrder: true,
            positions: &positions,
            characterIndexes: &indexes
        )
        guard actual > 0 else { return fallback }

        let visible = model.visibleRect
        let visibleMinX = visible.minX - textOrigin.x
        let visibleMaxX = visible.maxX - textOrigin.x

        if fallback == initial,
           (0..<actual).contains(where: {
               indexes[$0] == initial && positions[$0] >= visibleMinX && positions[$0] <= visibleMaxX
           })
        {
            return initial
        }

        var best: (index: Int, distance: CGFloat)?
        for i in 0..<actual {
            let index = indexes[i]
            guard boundaryIndex(for: index) == index else { continue }
            let x = positions[i]
            guard x >= visibleMinX, x <= visibleMaxX else { continue }
            let distance = abs(x - localPoint.x)
            if best.map({ distance < $0.distance }) ?? true {
                best = (index, distance)
            }
        }
        // If no grapheme boundary falls inside a very narrow crop, fall back to
        // the rounded cluster boundary (which may sit just outside the crop)
        // rather than splitting a composed character.
        return best?.index ?? fallback
    }

    private func applyTextStyle() {
        guard let textView else { return }
        let colorChoice = model.displayedColor ?? model.color
        let sizeChoice = model.displayedSize ?? model.size
        let attributes = AnnotationRenderer.textAttributes(color: colorChoice, size: sizeChoice)
        let font = attributes[.font] as? NSFont ?? .systemFont(ofSize: sizeChoice.fontSize)
        let color = attributes[.foregroundColor] as? NSColor ?? .red

        textView.font = font
        textView.textColor = color
        textView.insertionPointColor = color
        textView.typingAttributes = attributes
        // At least one line tall, so the cursor shows before anything is
        // typed.
        let lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: font))
        textView.minSize = CGSize(width: 4, height: lineHeight)
        fitTextViewToText()
    }

    /// Copy, Save and Close call this before they flatten the picture. Their
    /// shortcuts also work while the mouse button is held down, so a drag
    /// still in progress (drawing, moving or resizing a mark, or cropping)
    /// is finished as if the button had been let go. Otherwise a black box
    /// on screen could be missing from the copy.
    func finishEditing() {
        commitText()
        finishDrag()
        eyedropper.cancelDrag()
    }

    private func commitText() {
        guard let textView, let origin = textOrigin else { return }
        let editingID = model.editingTextID
        // Clear these first: removing the view ends its editing session,
        // which calls back into this method.
        self.textView = nil
        textOrigin = nil
        stopObservingTypingUndo()
        textView.undoManager?.removeAllActions()
        model.clearTypingUndoState()

        let text = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        textView.removeFromSuperview()
        if let editingID {
            model.finishEditingText(id: editingID, text: text)
        } else if !text.isEmpty {
            // Choosing another tool ends the typing too. Its presses are for
            // marks of its own.
            let keepsHold = model.tool == .text || model.tool == .select
            model.add(.text(text, origin: origin), selecting: keepsHold)
        }
        window?.makeFirstResponder(self)
    }

    private func observeTypingUndo(for textView: NSTextView) {
        stopObservingTypingUndo()
        guard let undoManager = textView.undoManager else { return }
        observedUndoManager = undoManager
        let center = NotificationCenter.default
        for name: Notification.Name in [
            .NSUndoManagerDidUndoChange,
            .NSUndoManagerDidRedoChange,
            .NSUndoManagerDidCloseUndoGroup,
        ] {
            center.addObserver(self, selector: #selector(typingUndoDidChange), name: name, object: undoManager)
        }
    }

    private func stopObservingTypingUndo() {
        guard let observedUndoManager else { return }
        let center = NotificationCenter.default
        for name: Notification.Name in [
            .NSUndoManagerDidUndoChange,
            .NSUndoManagerDidRedoChange,
            .NSUndoManagerDidCloseUndoGroup,
        ] {
            center.removeObserver(self, name: name, object: observedUndoManager)
        }
        self.observedUndoManager = nil
    }

    @objc private func typingUndoDidChange(_ notification: Notification) {
        syncTypingUndoState()
    }

    private func syncTypingUndoState() {
        guard let textView else { return }
        let undoManager = textView.undoManager
        model.setTypingUndoState(
            canUndo: undoManager?.canUndo ?? false,
            canRedo: undoManager?.canRedo ?? false
        )
    }

    func textDidChange(_ notification: Notification) {
        fitTextViewToText()
        syncTypingUndoState()
    }

    private func fitTextViewToText() {
        guard
            let textView,
            let layoutManager = textView.layoutManager,
            let container = textView.textContainer
        else {
            return
        }

        // Height: lay the text out now and ask how far down it reaches. The
        // "extra line fragment" is the empty line after a trailing Return,
        // where the cursor sits; it has no characters but still needs room.
        layoutManager.ensureLayout(for: container)
        let usedHeight = max(
            layoutManager.usedRect(for: container).maxY,
            layoutManager.extraLineFragmentUsedRect.maxY
        )

        // Width: the widest line, measured line by line. (The layout
        // manager's own answer is no use here: for text with line breaks it
        // reports the full width of the unlimited layout area.)
        let attributes: [NSAttributedString.Key: Any] = [.font: textView.font as Any]
        let widestLine = textView.string
            .components(separatedBy: .newlines)
            .map { ($0 as NSString).size(withAttributes: attributes).width }
            .max() ?? 0

        textView.setFrameSize(
            CGSize(
                // A little spare width so the cursor after the last
                // character is not cut off.
                width: max(ceil(widestLine) + 2, textView.minSize.width),
                height: max(ceil(usedHeight), textView.minSize.height)
            )
        )
    }

    func textDidEndEditing(_ notification: Notification) {
        commitText()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            commitText()
            return true
        }
        return false
    }

    // MARK: - Cursor

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate],
                owner: self
            )
        )
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: imagePoint(of: event))
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(at: imagePoint(of: event))
        eyedropper.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        eyedropper.mouseExited()
        if window?.isKeyWindow == true,
           activeResize == nil, moveStart == nil, dragStart == nil, draft == nil
        {
            NSCursor.arrow.set()
        }
        super.mouseExited(with: event)
    }

    private func updateCursorForCurrentPointer() {
        guard let window, window.isKeyWindow else { return }
        let viewPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard visibleRect.contains(viewPoint) else { return }
        let visible = model.visibleRect
        let imagePoint = CGPoint(x: viewPoint.x + visible.minX, y: viewPoint.y + visible.minY)
        updateCursor(at: imagePoint)
    }

    private func updateCursor(at point: CGPoint) {
        guard window?.isKeyWindow == true else { return }
        if let textView {
            let visible = model.visibleRect
            let viewPoint = CGPoint(x: point.x - visible.minX, y: point.y - visible.minY)
            if textView.frame.contains(viewPoint) {
                NSCursor.iBeam.set()
                return
            }
        }
        cursor(at: point).set()
    }

    private func cursor(at point: CGPoint) -> NSCursor {
        if let review = model.redactionReview {
            return review.index(at: point) != nil ? .pointingHand : .arrow
        }
        if let review = model.subjectReview {
            return review.index(at: point) != nil ? .pointingHand : .arrow
        }
        if let activeResize {
            return Self.cursor(for: activeResize.handle)
        }
        if model.tool != .select, moveStart != nil, !isPossiblyClick { return .closedHand }
        if model.tool != .select, let mark = model.selectedAnnotation {
            switch mark.grip(at: point, magnification: zoomScale, within: model.visibleRect) {
            case .move: return .openHand
            // The crosshair would look like drawing on.
            case .resize(.start), .resize(.end): return .openHand
            case .resize(let handle): return Self.cursor(for: handle)
            case nil: if mark.isInside(point) { return .openHand }
            }
        }
        switch model.tool {
        case .select:
            if model.editingTextID == nil,
               let selected = model.selectedAnnotation,
               let handle = selected.handle(at: point, magnification: zoomScale)
            {
                return Self.cursor(for: handle)
            }
            return .arrow
        case .text:
            return .iBeam
        default:
            return .crosshair
        }
    }

    private static func cursor(for handle: Annotation.Handle) -> NSCursor {
        switch handle {
        case .start, .end:
            return .crosshair
        case .topLeft, .top, .topRight, .right, .bottomRight, .bottom, .bottomLeft, .left:
            if #available(macOS 15.0, *) {
                let position: NSCursor.FrameResizePosition = switch handle {
                case .topLeft: .topLeft
                case .top: .top
                case .topRight: .topRight
                case .right: .right
                case .bottomRight: .bottomRight
                case .bottom: .bottom
                case .bottomLeft: .bottomLeft
                case .left: .left
                case .start, .end: .topLeft
                }
                return .frameResize(position: position, directions: .all)
            }
            // macOS 14 has no diagonal frame-resize cursors; macOS 15+ uses `.frameResize` above.
            switch handle {
            case .left, .right: return .resizeLeftRight
            case .top, .bottom: return .resizeUpDown
            case .topLeft, .topRight, .bottomLeft, .bottomRight, .start, .end: return .crosshair
            }
        }
    }
}
