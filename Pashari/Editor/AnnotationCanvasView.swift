import AppKit
import Carbon.HIToolbox

final class AnnotationCanvasView: NSView, NSTextViewDelegate {
    private let model: EditorModel

    var onKeepSubjects: (() -> Void)?

    var onPictureResize: ((_ previous: CGRect, _ scrolledTo: CGPoint) -> Void)?
    private var shownPicture: CGRect

    private(set) lazy var eyedropper = EyedropperController(model: model, canvas: self)

    private var draft: Annotation?
    private var cropDrag: CropDrag?
    private var dragStart: CGPoint?

    private var moveStart: CGPoint?
    private var moveOffset: CGSize?

    private var isPossiblyClick = false
    private static let clickSlop: CGFloat = 3

    static let penFrameDelay: Duration = .milliseconds(700)
    private var penFrameTask: Task<Void, Never>? {
        didSet { oldValue?.cancel() }
    }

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

    private var textView: NSTextView?
    private var textOrigin: CGPoint?
    private weak var observedUndoManager: UndoManager?

    private weak var observedClipView: NSClipView?
    private var lastZoomScale: CGFloat = 1

    init(model: EditorModel) {
        self.model = model
        shownPicture = model.visibleRect
        super.init(frame: CGRect(origin: .zero, size: shownPicture.size))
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

    private func documentDidChange() {
        let previous = shownPicture
        shownPicture = model.visibleRect
        if shownPicture.size != previous.size {
            let scrolledTo = enclosingScrollView?.documentVisibleRect.origin ?? .zero
            setFrameSize(shownPicture.size)
            onPictureResize?(previous, scrolledTo)
        }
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

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let visible = model.visibleRect

        context.saveGState()
        context.translateBy(x: -visible.minX, y: -visible.minY)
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
                annotations.append(Self.isLargeEnough(activeResize.current.shape) ? activeResize.current : annotation)
            } else if annotation.id == model.selectedID, let moveOffset {
                annotations.append(annotation.translated(by: moveOffset))
            } else {
                annotations.append(annotation)
            }
        }
        if let draft, Self.isLargeEnough(draft.shape) {
            annotations.append(draft)
        }
        let selected = annotations.first { $0.id == model.selectedID }
        let heldRedaction = takeHeldRedaction(from: &annotations)
        AnnotationRenderer.draw(
            annotations,
            over: model.screenshot,
            blurredImage: model.blurredImage(for: annotations),
            in: context
        )
        if let heldRedaction {
            drawSeeThroughRedaction(heldRedaction, in: context)
        }

        if let review = model.redactionReview {
            drawRedactionReview(review, in: context)
        } else if let review = model.subjectReview {
            drawSubjectReview(review, in: context)
        } else if model.editingTextID == nil, let selected {
            if model.tool == .select {
                drawSelection(for: selected, in: context)
            } else {
                drawGrips(of: selected, in: context)
            }
        }

        if let frame = cropDrag?.rect ?? model.pendingCrop {
            drawCropFrame(frame, in: context)
        }
        context.restoreGState()
    }

    private func drawCropFrame(_ frame: CGRect, in context: CGContext) {
        let visible = model.visibleRect
        context.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        context.addRect(visible)
        context.addRect(frame)
        context.fillPath(using: .evenOdd)
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(1 / zoomScale)
        context.stroke(frame)

        // Dots on the picture's own edge move in, or half of them would be
        // cut off, but not past where the frame can be grabbed.
        let radius = (Annotation.handleDiameter + Annotation.handleLineWidth) / 2 / zoomScale
        let room = visible.insetBy(dx: min(radius, frame.width / 4), dy: min(radius, frame.height / 4))
        let handles = Annotation(shape: .rectangle(frame), color: .white, size: .small).handles(magnification: zoomScale)
        drawHandles(handles.map { Annotation.clamped($0.point, to: room) }, scale: zoomScale, in: context)
    }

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

    /// Drawn here, not by AnnotationRenderer: exports use that too, and a
    /// redaction in an export must never be see-through.
    private func drawSeeThroughRedaction(_ rect: CGRect, in context: CGContext) {
        let unit = 1 / zoomScale
        context.saveGState()
        context.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        context.fill(rect)
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(unit)
        context.stroke(rect.insetBy(dx: -unit / 2, dy: -unit / 2))
        context.restoreGState()
    }

    private func takeHeldRedaction(from annotations: inout [Annotation]) -> CGRect? {
        let heldID: UUID? = if let draft {
            draft.id
        } else if let activeResize {
            activeResize.didDrag ? activeResize.original.id : nil
        } else {
            moveOffset == nil ? nil : model.selectedID
        }
        guard let index = annotations.firstIndex(where: { $0.id == heldID }),
              case .redaction(let rect) = annotations[index].shape
        else { return nil }
        annotations.remove(at: index)
        return rect
    }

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

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let hit = super.hitTest(point) { return hit }
        guard let superview else { return nil }
        return cropGrip(at: imagePoint(from: convert(point, from: superview))) == nil ? nil : self
    }

    private func cropGrip(at point: CGPoint) -> CropDrag.Grip? {
        model.pendingCrop.flatMap { CropDrag.grip(of: $0, at: point, magnification: zoomScale) }
    }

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
        case .arrow, .line, .rectangle, .ellipse, .blur, .redact:
            dragStart = point
        case .crop:
            cropDrag = CropDrag(at: unclampedImagePoint(of: event), frame: model.pendingCrop, magnification: zoomScale)
            updateCursor(at: unclampedImagePoint(of: event))
        case .eyedropper:
            eyedropper.mouseDown(with: event)
        }
    }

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
            let pointer = unclampedImagePoint(of: event)
            if isPossiblyClick, hypot(pointer.x - moveStart.x, pointer.y - moveStart.y) * zoomScale < Self.clickSlop {
                return
            }
            isPossiblyClick = false
            moveOffset = CGSize(width: point.x - moveStart.x, height: point.y - moveStart.y)
        } else if cropDrag != nil {
            moveCrop(with: event)
        } else if let dragStart {
            let end = event.modifierFlags.contains(.shift)
                ? model.tool.constrainedEnd(from: dragStart, to: point, within: model.visibleRect)
                : point
            if let shape = model.tool.shape(from: dragStart, to: end) {
                draft = makeDraft(shape)
            }
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        eyedropper.mouseUp(with: event)
        if let resize = activeResize, resize.didDrag {
            updateResize(to: unclampedImagePoint(of: event), constrained: event.modifierFlags.contains(.shift))
        }
        moveCrop(with: event)
        if isPossiblyClick { mouseDragged(with: event) }
        let clickPoint = isPossiblyClick ? moveStart : nil
        let confirmsCrop = event.clickCount == 2 && cropDrag?.grip == .inside && cropDrag?.rect == nil
        finishDrag()
        if confirmsCrop { model.applyPendingCrop() }
        if let clickPoint {
            model.deselect()
            place(at: clickPoint)
        }

        let viewPoint = convert(event.locationInWindow, from: nil)
        if visibleRect.contains(viewPoint) || cropGrip(at: unclampedImagePoint(of: event)) != nil {
            updateCursor(at: unclampedImagePoint(of: event))
        } else if window?.isKeyWindow == true {
            NSCursor.arrow.set()
        }
    }

    private func moveCrop(with event: NSEvent) {
        cropDrag?.move(
            to: unclampedImagePoint(of: event),
            within: model.visibleRect,
            scale: model.screenshot.scale,
            magnification: zoomScale
        )
    }

    private func finishDrag() {
        let finishedResize = activeResize
        let finishedMove = moveStart != nil ? moveOffset : nil
        let finishedCrop = cropDrag?.rect
        let finishedDraft = draft

        draft = nil
        cropDrag = nil
        dragStart = nil
        moveStart = nil
        moveOffset = nil
        isPossiblyClick = false
        activeResize = nil

        if let finishedResize, finishedResize.didDrag {
            if Self.isLargeEnough(finishedResize.current.shape) {
                model.updateSelectedShape(finishedResize.current.shape)
            }
        } else if let finishedMove {
            model.moveSelected(by: finishedMove)
        } else if let finishedCrop {
            model.pendingCrop = finishedCrop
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

    private func unclampedImagePoint(of event: NSEvent) -> CGPoint {
        imagePoint(from: convert(event.locationInWindow, from: nil))
    }

    private func imagePoint(from point: CGPoint) -> CGPoint {
        let visible = model.visibleRect
        return CGPoint(x: point.x + visible.minX, y: point.y + visible.minY)
    }

    private func imagePoint(of event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        let visible = model.visibleRect
        return CGPoint(
            x: min(max(point.x, 0), visible.width) + visible.minX,
            y: min(max(point.y, 0), visible.height) + visible.minY
        )
    }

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

    @objc func undo(_ sender: Any?) {
        if let typingUndo = textView?.undoManager {
            if typingUndo.canUndo {
                typingUndo.undo()
                applyTextStyle()
            }
            syncTypingUndoState()
        } else if cropDrag != nil {
            cancelDrag()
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
        } else if cropDrag == nil {
            changeHistory(model.redo)
        }
    }

    private func changeHistory(_ change: () -> Void) {
        cancelDrag()
        let wasCutout = model.screenshot.isCutout
        let origin = model.visibleRect.origin
        change()

        guard model.screenshot.isCutout != wasCutout else { return }
        let dx = model.visibleRect.minX - origin.x
        let dy = model.visibleRect.minY - origin.y
        dragStart?.x += dx
        dragStart?.y += dy
        draft = draft?.translated(by: CGSize(width: dx, height: dy))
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
        if confirmCrop(with: event) || chooseTool(with: event) || eyedropper.keyDown(with: event) || nudge(with: event) { return }
        switch Int(event.keyCode) {
        case kVK_Delete, kVK_ForwardDelete:
            cancelDrag()
            model.deleteSelected()
        case kVK_Escape:
            if activeResize != nil || moveStart != nil || cropDrag != nil {
                cancelDrag()
            } else if model.pendingCrop != nil {
                model.pendingCrop = nil
            } else {
                model.deselect()
            }
        default:
            super.keyDown(with: event)
        }
    }

    private func confirmCrop(with event: NSEvent) -> Bool {
        guard [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)),
              cropDrag?.rect != nil || model.pendingCrop != nil
        else { return false }
        finishEditing()
        return true
    }

    private func chooseTool(with event: NSEvent) -> Bool {
        guard model.canEdit, event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]),
              let tool = KeyLetter.letter(of: event).flatMap(EditorTool.init(key:))
        else { return false }
        if model.tool != tool {
            finishEditing()
            model.tool = tool
        }
        return true
    }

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
        if !event.isARepeat { model.beginNudge() }
        guard activeResize == nil, moveStart == nil else { return true }
        showPenFrame()
        model.nudgeSelected(by: offset)
        return true
    }

    private func cancelDrag() {
        guard activeResize != nil || moveStart != nil || cropDrag != nil else { return }
        activeResize = nil
        cropDrag = nil
        moveStart = nil
        moveOffset = nil
        isPossiblyClick = false
        needsDisplay = true
        updateCursorForCurrentPointer()
    }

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
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false

        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0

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
        let lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: font))
        textView.minSize = CGSize(width: 4, height: lineHeight)
        fitTextViewToText()
    }

    func finishEditing() {
        commitText()
        finishDrag()
        model.applyPendingCrop()
        eyedropper.cancelDrag()
    }

    private func commitText() {
        guard let textView, let origin = textOrigin else { return }
        let editingID = model.editingTextID
        // Removing the text view calls commitText() again.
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

        layoutManager.ensureLayout(for: container)
        let usedHeight = max(
            layoutManager.usedRect(for: container).maxY,
            layoutManager.extraLineFragmentUsedRect.maxY
        )

        let attributes: [NSAttributedString.Key: Any] = [.font: textView.font as Any]
        let widestLine = textView.string
            .components(separatedBy: .newlines)
            .map { ($0 as NSString).size(withAttributes: attributes).width }
            .max() ?? 0

        textView.setFrameSize(
            CGSize(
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
        updateCursor(at: unclampedImagePoint(of: event))
    }

    func pointerMovedOutside(with event: NSEvent) {
        guard window?.isKeyWindow == true else { return }
        let point = unclampedImagePoint(of: event)
        (cropGrip(at: point) == nil ? .arrow : cursor(at: point)).set()
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(at: unclampedImagePoint(of: event))
        eyedropper.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        eyedropper.mouseExited()
        if window?.isKeyWindow == true,
           activeResize == nil, moveStart == nil, dragStart == nil, draft == nil, cropDrag == nil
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
        case .crop:
            switch cropDrag.map(\.grip) ?? cropGrip(at: point) {
            case .handle(let handle, _): return Self.cursor(for: handle)
            case .inside: return cropDrag == nil ? .openHand : .closedHand
            case nil: return .crosshair
            }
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
            switch handle {
            case .left, .right: return .resizeLeftRight
            case .top, .bottom: return .resizeUpDown
            case .topLeft, .topRight, .bottomLeft, .bottomRight, .start, .end: return .crosshair
            }
        }
    }
}
