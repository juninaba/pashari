import CoreGraphics
import Foundation
import Observation

/// `@Observable` makes SwiftUI views that read these properties redraw when
/// they change. The AppKit canvas is not SwiftUI, so it is told through
/// `onDocumentChange` (the document or the selection changed),
/// `onToolChange` and `onStyleChange` instead.
@Observable
final class EditorModel {
    private struct State: Equatable {
        let screenshot: Screenshot
        let document: AnnotationDocument
    }

    private var history: History<State>
    /// The picture right after the last arrow key moved a mark.
    @ObservationIgnored private var nudged: State?
    var screenshot: Screenshot { history.current.screenshot }
    private let renderBlur: @MainActor (Screenshot) -> CGImage?

    var tool: EditorTool = .arrow {
        didSet {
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

    /// True while Pin, Copy or Save turns the picture into a PNG. The picture
    /// cannot change meanwhile: a change would be missing from the result,
    /// and lost when the window closes after it.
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

    var canEdit: Bool { !isBusy && redactionReview == nil && subjectReview == nil }

    /// The mark picked with the select tool, or the one just drawn. Not part
    /// of the undo history: selecting something is not a change to the
    /// picture.
    private(set) var selectedID: UUID?

    private struct TextEditingState: Equatable {
        let id: UUID
        var color: AnnotationColor
        var size: StrokeSize
    }

    /// An existing text mark currently open for inline re-editing, with its
    /// uncommitted style so toolbar changes take effect live and commit in one
    /// undo step together with the text.
    private var editingText: TextEditingState?

    var editingTextID: UUID? { editingText?.id }

    /// The mark the toolbar's colours and sizes are for. While drawing they
    /// are for the next mark, although the last one is still selected:
    /// someone who draws on in blue should not turn it blue as well.
    private var styledAnnotation: Annotation? {
        tool == .select ? selectedAnnotation : nil
    }

    /// The colour and size shown as active in the toolbar: the mark being
    /// edited or selected (nil when it has no colour or size, such as a blur),
    /// or the default style for new marks.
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

    /// While an inline text view is open, toolbar Undo/Redo reflect its
    /// typing stack rather than the document history underneath.
    private var typingUndo: TypingUndoState?

    @ObservationIgnored var onDocumentChange: (() -> Void)?
    @ObservationIgnored var onRevealRedaction: ((CGRect) -> Void)?
    @ObservationIgnored var onToolChange: (() -> Void)?
    @ObservationIgnored var onStyleChange: (() -> Void)?

    /// For the Pick Color tool. It reads the finished picture, so it cannot
    /// give away what a mark covers.
    @ObservationIgnored private(set) lazy var eyedropper = Eyedropper(defaults: defaults) { [weak self] in
        guard let self else { throw CaptureError.cannotApplyEdits }
        return try flattened().image
    }

    @ObservationIgnored private let defaults: UserDefaults

    @ObservationIgnored private var blurSource: CGImage?
    @ObservationIgnored private var cachedBlurredImage: CGImage?

    /// `defaults` has no default value on purpose: tests run inside the real
    /// app, and must not change the user's settings by leaving it out.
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

    // MARK: - Document

    var document: AnnotationDocument { history.current.document }
    var canUndo: Bool { typingUndo?.canUndo ?? history.canUndo }
    var canRedo: Bool { typingUndo?.canRedo ?? history.canRedo }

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

    /// `selecting` keeps hold of the new mark, to be corrected right away.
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

    /// Crops to `rect` (in image points), within what is visible now.
    ///
    /// Each edge first moves to the nearest whole pixel. In a zoomed editor
    /// the mouse lands between pixels, and an image cut there would have to
    /// be resampled to be saved, which blurs it.
    func crop(to rect: CGRect) {
        let clipped = rect.snappedToPixels(scale: screenshot.scale).intersection(visibleRect)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return }
        var document = self.document
        document.cropRect = clipped
        apply(document)
    }

    /// The cutout replaces the visible part of the image. Keep annotations
    /// editable in the new coordinates, including any redactions.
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
        history.undo()
        dropStaleSelection()
        onDocumentChange?()
    }

    func redo() {
        guard canEdit else { return }
        history.redo()
        dropStaleSelection()
        onDocumentChange?()
    }

    // MARK: - Smart redaction

    private var redactions: [CGRect] {
        document.annotations.compactMap { annotation in
            if case .redaction(let box) = annotation.shape { box } else { nil }
        }
    }

    /// Pick an earlier box with Select, or use the last box drawn with Redact.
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
        // The next search goes on from the last box, unless the user picked
        // one with Select.
        if tool == .redact { selectedID = nil }
        cancelSmartRedaction()
        apply(document)
    }

    // MARK: - Selection

    var selectedAnnotation: Annotation? {
        document.annotations.first { $0.id == selectedID }
    }

    /// Selects the topmost mark at `point` (in image points), or clears the
    /// selection when there is none. Returns whether something was hit.
    @discardableResult
    func select(at point: CGPoint) -> Bool {
        setSelection(document.topmostAnnotation(at: point)?.id)
        return selectedID != nil
    }

    func deselect() {
        setSelection(nil)
    }

    /// Applies a colour picked from the toolbar: restyles the mark picked with
    /// the select tool (when it has a colour) or the text being edited, and
    /// becomes the default for new marks.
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

    /// Applies a size picked from the toolbar: restyles the mark picked with
    /// the select tool (when it has a size) or the text being edited, and
    /// becomes the default for new marks.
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

    // Here and in the next editor.

    private func useForNewMarks(_ newColor: AnnotationColor) {
        color = newColor
        Preferences.setAnnotationColor(newColor, in: defaults)
    }

    private func useForNewMarks(_ newSize: StrokeSize) {
        size = newSize
        Preferences.setAnnotationSize(newSize, in: defaults)
    }

    /// Moves the selected mark. One call is one undo step.
    func moveSelected(by offset: CGSize) {
        guard offset != .zero else { return }
        updateSelected { $0 = $0.translated(by: offset) }
    }

    /// Moves the selected mark by an arrow key. `isRepeat` is true while the
    /// key is held down: the whole way is one undo step then.
    ///
    /// The mark stops before it is out of sight, where it could not be
    /// picked up again.
    func nudgeSelected(by offset: CGSize, isRepeat: Bool) {
        // Also when the edge stops the mark: what follows is not the step
        // before this press.
        if !isRepeat { nudged = nil }
        guard canEdit, let selected = selectedAnnotation else { return }
        let moved = selected.translated(by: offset)
        guard moved.bounds.intersects(visibleRect) || !selected.bounds.intersects(visibleRect) else { return }

        // Another change in between, such as an undo, keeps a step of its own.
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

    /// Replaces the selected mark's shape (for example after a handle drag).
    /// One call is one undo step.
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

    /// Commits an inline edit to an existing text mark. Empty text removes
    /// the mark. One call is at most one undo step.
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

    /// After undo or redo the selected mark may no longer exist.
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

    // MARK: - Rendering

    /// Generates the blurred copy when a blur mark first needs it. The
    /// canvas remembers a failure across redraws. Flattening can retry it.
    func blurredImage(for annotations: [Annotation], retryOnFailure: Bool = false) -> CGImage? {
        guard annotations.contains(where: \.isBlur) else { return nil }
        if blurSource !== screenshot.image || (retryOnFailure && cachedBlurredImage == nil) {
            blurSource = screenshot.image
            cachedBlurredImage = renderBlur(screenshot)
        }
        return cachedBlurredImage
    }

    /// The screenshot with everything baked in, ready to pin, copy or save.
    /// Returns the untouched original when nothing was changed.
    func flattened() throws -> Screenshot {
        guard !document.isEmpty else { return screenshot }
        return try AnnotationRenderer.flatten(
            screenshot,
            with: document,
            blurredImage: blurredImage(for: document.annotations, retryOnFailure: true)
        )
    }
}
