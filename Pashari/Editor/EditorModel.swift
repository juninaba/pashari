import CoreGraphics
import Foundation
import Observation

@Observable
final class EditorModel {
    private struct State: Equatable {
        let screenshot: Screenshot
        let document: AnnotationDocument
    }

    private var history: History<State>
    @ObservationIgnored private var nudged: State?
    var screenshot: Screenshot { history.current.screenshot }
    private let renderBlur: @MainActor (Screenshot) -> CGImage?

    var tool: EditorTool = .arrow {
        didSet {
            if tool != .crop {
                applyPendingCrop()
            }
            if tool != .select {
                deselect()
            }
            onToolChange?()
        }
    }
    var color: AnnotationColor {
        didSet {
            if editingText != nil, editingText?.color != color {
                editingText?.color = color
            }
            onStyleChange?()
        }
    }
    var size: StrokeSize {
        didSet {
            if editingText != nil, editingText?.size != size {
                editingText?.size = size
            }
            onStyleChange?()
        }
    }

    var isExporting = false
    var isRemovingBackground = false
    var isBusy: Bool { isExporting || isRemovingBackground }

    var redactionReview: RedactionReview? {
        didSet {
            onDocumentChange?()
            if let box = redactionReview?.currentBox, box != oldValue?.currentBox {
                onRevealRedaction?(box)
            }
        }
    }
    @ObservationIgnored private var redactionTask: Task<Void, Never>?

    var subjectReview: SubjectReview? {
        didSet {
            onDocumentChange?()
            if let box = subjectReview?.currentBox, box != oldValue?.currentBox {
                onRevealRedaction?(box)
            }
        }
    }

    /// The crop frame while it can still be adjusted, in image points. It is
    /// on top of the document and not part of the undo history.
    var pendingCrop: CGRect? {
        didSet { onDocumentChange?() }
    }

    var canEdit: Bool { !isBusy && redactionReview == nil && subjectReview == nil }

    private(set) var selectedID: UUID?

    private struct TextEditingState: Equatable {
        let id: UUID
        var color: AnnotationColor
        var size: StrokeSize
    }

    private var editingText: TextEditingState?

    var editingTextID: UUID? { editingText?.id }

    private var styledAnnotation: Annotation? {
        tool == .select ? selectedAnnotation : nil
    }

    var displayedColor: AnnotationColor? {
        if let editingText { return editingText.color }
        if let selected = styledAnnotation {
            return selected.supportsStyle ? selected.color : nil
        }
        return color
    }

    var displayedSize: StrokeSize? {
        if let editingText { return editingText.size }
        if let selected = styledAnnotation {
            return selected.supportsStyle ? selected.size : nil
        }
        return size
    }

    var canEditStyle: Bool {
        if editingText != nil { return true }
        return styledAnnotation?.supportsStyle ?? true
    }

    private struct TypingUndoState: Equatable {
        var canUndo: Bool
        var canRedo: Bool
    }

    private var typingUndo: TypingUndoState?

    @ObservationIgnored var onDocumentChange: (() -> Void)?
    @ObservationIgnored var onRevealRedaction: ((CGRect) -> Void)?
    @ObservationIgnored var onToolChange: (() -> Void)?
    @ObservationIgnored var onStyleChange: (() -> Void)?

    @ObservationIgnored private(set) lazy var eyedropper = Eyedropper(defaults: defaults) { [weak self] in
        guard let self else { throw CaptureError.cannotApplyEdits }
        return try flattened().image
    }

    @ObservationIgnored private let defaults: UserDefaults

    @ObservationIgnored private var blurSource: CGImage?
    @ObservationIgnored private var cachedBlurredImage: CGImage?

    init(
        screenshot: Screenshot,
        renderBlur: @escaping @MainActor (Screenshot) -> CGImage? = AnnotationRenderer.blurredImage(of:),
        defaults: UserDefaults
    ) {
        history = History(State(screenshot: screenshot, document: AnnotationDocument()))
        self.renderBlur = renderBlur
        self.defaults = defaults
        color = Preferences.annotationColor(in: defaults)
        size = Preferences.annotationSize(in: defaults)
    }

    var document: AnnotationDocument { history.current.document }
    var canUndo: Bool { typingUndo?.canUndo ?? (pendingCrop != nil || history.canUndo) }
    var canRedo: Bool { typingUndo?.canRedo ?? (pendingCrop == nil && history.canRedo) }

    func setTypingUndoState(canUndo: Bool, canRedo: Bool) {
        let next = TypingUndoState(canUndo: canUndo, canRedo: canRedo)
        if typingUndo != next {
            typingUndo = next
        }
    }

    func clearTypingUndoState() {
        typingUndo = nil
    }

    var imageBounds: CGRect {
        CGRect(origin: .zero, size: screenshot.pointSize)
    }

    var visibleRect: CGRect {
        document.cropRect ?? imageBounds
    }

    func add(_ shape: Annotation.Shape, selecting: Bool = false) {
        guard canEdit else { return }
        let annotation = Annotation(shape: shape, color: color, size: size)
        var document = self.document
        document.annotations.append(annotation)
        if selecting {
            selectedID = annotation.id
        }
        apply(document)
    }

    func crop(to rect: CGRect) {
        let clipped = rect.snappedToPixels(scale: screenshot.scale).intersection(visibleRect)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1, clipped != visibleRect else { return }
        var document = self.document
        document.cropRect = clipped
        apply(document)
    }

    /// Copy, Save, Pin, closing and choosing another tool confirm the frame
    /// too. What it leaves out may be there to be hidden, and looks gone.
    func applyPendingCrop() {
        guard let rect = pendingCrop else { return }
        pendingCrop = nil
        crop(to: rect)
    }

    func applyCutout(_ image: CGImage) {
        var document = self.document
        var frame = screenshot.screenFrame
        if let crop = document.cropRect {
            frame = screenshot.screenFrame(forImageRect: crop)
            let offset = CGSize(width: -crop.minX, height: -crop.minY)
            document.annotations = document.annotations.map { $0.translated(by: offset) }
            document.cropRect = nil
        }
        let cutout = Screenshot(
            image: image, scale: screenshot.scale, capturedAt: screenshot.capturedAt,
            screenFrame: frame, isCutout: true
        )
        history.apply(State(screenshot: cutout, document: document))
        onDocumentChange?()
    }

    func undo() {
        guard canEdit else { return }
        guard pendingCrop == nil else {
            pendingCrop = nil
            return
        }
        history.undo()
        dropStaleSelection()
        onDocumentChange?()
    }

    func redo() {
        guard canEdit, pendingCrop == nil else { return }
        history.redo()
        dropStaleSelection()
        onDocumentChange?()
    }

    private var redactions: [CGRect] {
        document.annotations.compactMap { annotation in
            if case .redaction(let box) = annotation.shape { box } else { nil }
        }
    }

    var redactionSource: CGRect? {
        if case .redaction(let box) = selectedAnnotation?.shape { return box }
        guard tool == .redact else { return nil }
        return redactions.last { $0.intersects(visibleRect) }
    }

    @discardableResult
    func startSmartRedaction() -> Task<Void, Never>? {
        guard canEdit, let source = redactionSource else { return nil }
        let search = SmartRedaction(source: source)
        let crop = visibleRect
        guard let image = screenshot.cropped(to: crop)?.image else { return nil }
        let existing = redactions
        redactionReview = RedactionReview()
        redactionTask = Task { [weak self] in
            let review: RedactionReview
            do {
                let boxes = try await search.find(in: image, visibleRect: crop, excluding: existing)
                review = boxes.isEmpty
                    ? RedactionReview(message: String(localized: "No new matches found. Check the image before sharing."))
                    : RedactionReview(boxes: boxes)
            } catch SmartRedaction.SearchError.noSourceText {
                review = RedactionReview(message: String(localized: "No text found under the redaction"))
            } catch {
                review = RedactionReview(message: String(localized: "Could not recognize text"))
            }
            guard !Task.isCancelled else { return }
            self?.redactionReview = review
        }
        return redactionTask
    }

    func cancelSmartRedaction() {
        redactionTask?.cancel()
        redactionTask = nil
        redactionReview = nil
    }

    func applySmartRedaction() {
        guard let review = redactionReview, !review.selected.isEmpty else { return }
        var document = self.document
        for index in review.boxes.indices where review.selected.contains(index) {
            document.annotations.append(Annotation(shape: .redaction(review.boxes[index]), color: color, size: size))
        }
        if tool == .redact { selectedID = nil }
        cancelSmartRedaction()
        apply(document)
    }

    var selectedAnnotation: Annotation? {
        document.annotations.first { $0.id == selectedID }
    }

    @discardableResult
    func select(at point: CGPoint) -> Bool {
        setSelection(document.topmostAnnotation(at: point)?.id)
        return selectedID != nil
    }

    func deselect() {
        setSelection(nil)
    }

    func chooseColor(_ newColor: AnnotationColor) {
        guard canEdit else { return }
        if editingText != nil {
            useForNewMarks(newColor)
            return
        }
        if let selected = styledAnnotation {
            guard selected.supportsStyle else { return }
            updateSelected { $0.color = newColor }
        }
        useForNewMarks(newColor)
    }

    func chooseSize(_ newSize: StrokeSize) {
        guard canEdit else { return }
        if editingText != nil {
            useForNewMarks(newSize)
            return
        }
        if let selected = styledAnnotation {
            guard selected.supportsStyle else { return }
            updateSelected { $0.size = newSize }
        }
        useForNewMarks(newSize)
    }

    private func useForNewMarks(_ newColor: AnnotationColor) {
        color = newColor
        Preferences.setAnnotationColor(newColor, in: defaults)
    }

    private func useForNewMarks(_ newSize: StrokeSize) {
        size = newSize
        Preferences.setAnnotationSize(newSize, in: defaults)
    }

    func moveSelected(by offset: CGSize) {
        guard offset != .zero else { return }
        updateSelected { $0 = $0.translated(by: offset) }
    }

    func beginNudge() {
        nudged = nil
    }

    func nudgeSelected(by offset: CGSize) {
        guard canEdit, let selected = selectedAnnotation else { return }
        let moved = selected.translated(by: offset)
        guard moved.bounds.intersects(visibleRect) || !selected.bounds.intersects(visibleRect) else { return }

        if history.current == nudged {
            var document = self.document
            document.annotations = document.annotations.map { $0.id == moved.id ? moved : $0 }
            history.amend(State(screenshot: screenshot, document: document))
            onDocumentChange?()
        } else {
            moveSelected(by: offset)
        }
        nudged = history.current
    }

    func updateSelectedShape(_ shape: Annotation.Shape) {
        updateSelected { $0.shape = shape }
    }

    func deleteSelected() {
        guard canEdit, selectedID != nil else { return }
        var document = self.document
        document.annotations.removeAll { $0.id == selectedID }
        selectedID = nil
        apply(document)
    }

    func beginEditingText(id: UUID) {
        guard canEdit,
              let annotation = document.annotations.first(where: { $0.id == id }),
              case .text = annotation.shape
        else {
            return
        }
        selectedID = id
        editingText = TextEditingState(id: id, color: annotation.color, size: annotation.size)
        onDocumentChange?()
    }

    func finishEditingText(id: UUID, text: String) {
        let style = editingText?.id == id ? editingText : nil
        editingText = nil

        var document = self.document
        guard canEdit,
              let index = document.annotations.firstIndex(where: { $0.id == id })
        else {
            onDocumentChange?()
            return
        }

        if text.isEmpty {
            document.annotations.remove(at: index)
            if selectedID == id {
                selectedID = nil
            }
            apply(document)
        } else if case .text(_, let origin) = document.annotations[index].shape {
            document.annotations[index].shape = .text(text, origin: origin)
            if let style {
                document.annotations[index].color = style.color
                document.annotations[index].size = style.size
            }
            apply(document)
        } else {
            onDocumentChange?()
        }
    }

    private func updateSelected(_ mutate: (inout Annotation) -> Void) {
        guard let selectedID else { return }
        var document = self.document
        guard let index = document.annotations.firstIndex(where: { $0.id == selectedID }) else {
            return
        }
        mutate(&document.annotations[index])
        apply(document)
    }

    private func setSelection(_ id: UUID?) {
        guard id != selectedID else { return }
        selectedID = id
        onDocumentChange?()
    }

    private func dropStaleSelection() {
        if selectedAnnotation == nil {
            selectedID = nil
        }
        if let id = editingText?.id, !document.annotations.contains(where: { $0.id == id }) {
            editingText = nil
        }
    }

    private func apply(_ document: AnnotationDocument) {
        guard canEdit else { return }
        history.apply(State(screenshot: screenshot, document: document))
        onDocumentChange?()
    }

    func blurredImage(for annotations: [Annotation], retryOnFailure: Bool = false) -> CGImage? {
        guard annotations.contains(where: \.isBlur) else { return nil }
        if blurSource !== screenshot.image || (retryOnFailure && cachedBlurredImage == nil) {
            blurSource = screenshot.image
            cachedBlurredImage = renderBlur(screenshot)
        }
        return cachedBlurredImage
    }

    func flattened() throws -> Screenshot {
        guard !document.isEmpty else { return screenshot }
        return try AnnotationRenderer.flatten(
            screenshot,
            with: document,
            blurredImage: blurredImage(for: document.annotations, retryOnFailure: true)
        )
    }
}
