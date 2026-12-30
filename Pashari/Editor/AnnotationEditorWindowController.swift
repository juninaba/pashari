import AppKit
import SwiftUI

final class AnnotationEditorWindowController: NSObject, NSWindowDelegate {
    var onClose: ((Screenshot?) -> Void)?
    var onPin: ((Screenshot) async throws -> Void)?

    let model: EditorModel
    let window: Window
    let canvas: AnnotationCanvasView
    private let printView: EditorPrintView
    private let pasteboard: NSPasteboard
    private let showError: @MainActor (Error, String) -> Void
    private let playCutoutSound: @MainActor () -> Void
    private let saveDirectory: @MainActor () -> URL?
    private let scrollView = NSScrollView()
    private lazy var zoom = EditorZoom(scrollView: scrollView)
    private lazy var toolbar = NSHostingView(
        rootView: EditorToolbarView(
            model: model,
            onUndo: { [weak self] in self?.canvas.undo(nil) },
            onRedo: { [weak self] in self?.canvas.redo(nil) },
            onRemoveBackground: { [weak self] in self?.removeBackground() },
            onKeepSubjects: { [weak self] in self?.keepSelectedSubjects() },
            onFindSameText: { [weak self] in
                guard let self else { return }
                canvas.finishEditing()
                window.makeFirstResponder(canvas)
                model.startSmartRedaction()
            },
            onPin: { [weak self] in self?.pinToScreen() },
            onCopy: { [weak self] in self?.copyToClipboard() },
            onSave: { [weak self] in self?.saveToDisk() }
        )
    )
    private var thumbnailResult: Screenshot?
    /// Any other magnification is one the user chose. nil after zooming with
    /// the keys or by scrolling, which can end at the fitted one again.
    private var fittedMagnification: CGFloat?

    private static let minimumContentWidth: CGFloat = 900
    private static let minimumCanvasHeight: CGFloat = 280
    private static let canvasPadding: CGFloat = 24

    init(
        model: EditorModel,
        pasteboard: NSPasteboard = .general,
        showError: @escaping @MainActor (Error, String) -> Void = ErrorAlert.show(_:title:),
        playCutoutSound: @escaping @MainActor () -> Void = {
            if Preferences.playsCutoutSound() { CutoutSound.play() }
        },
        saveDirectory: @escaping @MainActor () -> URL? = { SaveFolder.resolve() }
    ) {
        self.model = model
        self.pasteboard = pasteboard
        self.showError = showError
        self.playCutoutSound = playCutoutSound
        self.saveDirectory = saveDirectory
        canvas = AnnotationCanvasView(model: model)
        printView = EditorPrintView(canvas: canvas)
        let screen = NSScreen.underMouse ?? NSScreen.main
        window = Window(
            contentRect: CGRect(
                origin: .zero,
                size: Self.initialContentSize(
                    for: model.screenshot.pointSize,
                    screenSize: screen?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
                )
            ),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        canvas.onKeepSubjects = { [weak self] in self?.keepSelectedSubjects() }
        canvas.onPictureResize = { [weak self] in self?.pictureDidResize(from: $0, scrolledTo: $1) }

        window.title = String(localized: "Annotate Screenshot")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = EditorStyle.header
        window.isReleasedWhenClosed = false
        window.contentMinSize = CGSize(
            width: Self.minimumContentWidth,
            height: Self.minimumCanvasHeight + EditorToolbarView.height
        )
        window.delegate = self
        window.contentView = makeContentView()

        let toolbarWidth = ceil(toolbar.fittingSize.width)
        if toolbarWidth > window.contentMinSize.width {
            window.contentMinSize.width = toolbarWidth
        }
        if let contentSize = window.contentView?.frame.size, contentSize.width < toolbarWidth {
            window.setContentSize(CGSize(width: toolbarWidth, height: contentSize.height))
        }
        if let screen {
            window.center(on: screen)
        } else {
            window.center()
        }
    }

    func show() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
        zoomToFit()
    }

    func zoomToFit() {
        fit(upTo: 1)
        fittedMagnification = scrollView.magnification
    }

    private func fit(upTo limit: CGFloat) {
        window.layoutIfNeeded()
        let padded = printView.frame.insetBy(dx: -Self.canvasPadding, dy: -Self.canvasPadding)
        let available = scrollView.frame.size
        let whole = min(limit, available.width / padded.width, available.height / padded.height)
        // The scroll bar takes room only where it is always shown.
        let besideScrollBar = NSScrollView.contentSize(
            forFrameSize: available, horizontalScrollerClass: nil, verticalScrollerClass: NSScroller.self,
            borderType: .noBorder, controlSize: .regular, scrollerStyle: scrollView.scrollerStyle
        )
        let width = min(limit, besideScrollBar.width / padded.width)

        if whole < width / 2 {
            scrollView.magnification = width
            printView.scroll(.zero)
        } else {
            scrollView.setMagnification(whole, centeredAt: CGPoint(x: padded.midX, y: padded.midY))
        }
    }

    /// After a crop, all of what is left is shown. Someone who had zoomed in
    /// stays as close as that allows. Undoing the crop leaves their zoom
    /// alone, and the picture where it was.
    private func pictureDidResize(from previous: CGRect, scrolledTo: CGPoint) {
        let current = model.visibleRect
        let isUsersZoom = scrollView.magnification != fittedMagnification
        let isCrop = previous.contains(current)
        if isUsersZoom, !isCrop {
            printView.scroll(CGPoint(
                x: scrolledTo.x + previous.minX - current.minX, y: scrolledTo.y + previous.minY - current.minY
            ))
        } else if isUsersZoom, scrollView.magnification > 1 {
            fit(upTo: scrollView.magnification)
        } else {
            zoomToFit()
            // Fitting put a tall picture back at its top.
            if !isCrop { canvas.scrollToVisible(previous.offsetBy(dx: -current.minX, dy: -current.minY)) }
        }
    }

    private func zoom(with event: NSEvent) -> Bool {
        if event.type == .scrollWheel {
            let before = scrollView.magnification
            guard zoom.scroll(with: event) else { return false }
            if scrollView.magnification != before { fittedMagnification = nil }
            return true
        }
        switch EditorZoom.action(for: event) {
        case .zoomIn: zoom.zoomIn()
        case .zoomOut: zoom.zoomOut()
        case .fit:
            zoomToFit()
            return true
        case nil: return false
        }
        fittedMagnification = nil
        return true
    }

    private func makeContentView() -> NSView {
        scrollView.contentView = CenteringClipView()
        scrollView.documentView = printView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.1
        scrollView.maxMagnification = 8

        let desk = EditorDeskView()
        let separator = NSBox()
        separator.boxType = .separator

        let container = NSView()
        let eyedropperOverlay = canvas.eyedropper.overlay
        for view in [desk, scrollView, eyedropperOverlay, toolbar, separator] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: container.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: EditorToolbarView.height),

            separator.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            desk.topAnchor.constraint(equalTo: scrollView.topAnchor),
            desk.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            desk.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            desk.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),

            eyedropperOverlay.topAnchor.constraint(equalTo: scrollView.topAnchor),
            eyedropperOverlay.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            eyedropperOverlay.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            eyedropperOverlay.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
        ])
        return container
    }

    static func initialContentSize(for imageSize: CGSize, screenSize: CGSize) -> CGSize {
        let maximum = CGSize(width: screenSize.width * 0.85, height: screenSize.height * 0.85)
        let margin = (canvasPadding + EditorPrintView.border) * 2
        let wanted = CGSize(
            width: imageSize.width + margin,
            height: imageSize.height + margin + EditorToolbarView.height
        )
        let minimumHeight = minimumCanvasHeight + EditorToolbarView.height
        return CGSize(
            width: max(min(wanted.width, maximum.width), minimumContentWidth),
            height: max(min(wanted.height, maximum.height), minimumHeight)
        )
    }

    @objc(copy:) func copyImage(_ sender: Any?) {
        copyToClipboard()
    }

    @objc func saveDocument(_ sender: Any?) {
        saveToDisk()
    }

    @discardableResult
    func removeBackground(
        using find: @escaping (CGImage) async throws -> FoundSubjects = SubjectCutout.find(in:)
    ) -> Task<Void, Never>? {
        guard model.canEdit, !model.screenshot.isCutout, window.attachedSheet == nil else { return nil }
        canvas.finishEditing()
        return cutOut {
            let area = self.model.visibleRect
            guard let source = self.model.screenshot.cropped(to: area) else {
                throw CaptureError.cannotApplyEdits
            }
            let subjects = try await find(source.image)
            guard subjects.outlines.count > 1 else { return try await subjects.cut([0]) }
            self.window.makeFirstResponder(self.canvas)
            self.model.subjectReview = SubjectReview(subjects: subjects, area: area)
            return nil
        }
    }

    @discardableResult
    func keepSelectedSubjects() -> Task<Void, Never>? {
        guard let review = model.subjectReview, !review.selected.isEmpty, !model.isBusy else { return nil }
        model.subjectReview = nil
        return cutOut { try await review.subjects.cut(review.selected) }
    }

    private func cutOut(_ step: @escaping () async throws -> CGImage?) -> Task<Void, Never> {
        model.isRemovingBackground = true
        return Task {
            defer { model.isRemovingBackground = false }
            do {
                if let image = try await step() {
                    model.applyCutout(image)
                    playCutoutSound()
                }
            } catch {
                showError(error, String(localized: "The background could not be removed"))
            }
        }
    }

    @discardableResult
    func pinToScreen() -> Task<Void, Never>? {
        guard let onPin else { return nil }
        return deliver(errorTitle: String(localized: "The screenshot could not be pinned"), to: onPin)
    }

    private func copyToClipboard() {
        guard model.canEdit, window.attachedSheet == nil else { return }
        let request = ClipboardRequest(for: pasteboard)
        deliver(errorTitle: String(localized: "The screenshot could not be copied")) { [pasteboard] screenshot in
            let png = try await ScreenshotWriter.pngData(for: screenshot)
            try request.checkIsCurrent()
            try Clipboard.copy(pngData: png, to: pasteboard)
        }
    }

    private func saveToDisk() {
        guard model.canEdit, window.attachedSheet == nil, let directory = saveDirectory() else { return }
        deliver(errorTitle: String(localized: "The screenshot could not be saved")) { screenshot in
            _ = try await ScreenshotWriter.save(screenshot, in: directory)
        }
    }

    @discardableResult
    private func deliver(
        errorTitle: String,
        to output: @escaping (Screenshot) async throws -> Void
    ) -> Task<Void, Never>? {
        guard model.canEdit, window.attachedSheet == nil else { return nil }
        canvas.finishEditing()
        let screenshot: Screenshot
        do {
            screenshot = try model.flattened()
        } catch {
            showError(error, errorTitle)
            return nil
        }

        model.isExporting = true
        return Task {
            do {
                try await output(screenshot)
                window.closeNow()
            } catch is CancellationError {
                model.isExporting = false
            } catch {
                model.isExporting = false
                showError(error, errorTitle)
            }
        }
    }

    private func requestClose() {
        guard !model.isBusy, window.attachedSheet == nil else { return }
        if model.redactionReview != nil { model.cancelSmartRedaction() }
        if model.subjectReview != nil { model.subjectReview = nil }
        canvas.finishEditing()
        do {
            thumbnailResult = try model.flattened()
            window.closeNow()
        } catch {
            showCloseError(error)
        }
    }

    private func showCloseError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "The screenshot could not be returned to the thumbnail")
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: String(localized: "Keep Editing"))
        alert.addButton(withTitle: String(localized: "Discard Screenshot")).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertSecondButtonReturn {
                self?.window.closeNow()
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        window.delegate = nil
        let result = thumbnailResult
        thumbnailResult = nil
        let notify = onClose
        onClose = nil
        notify?(result)
    }

    final class Window: NSWindow {
        private var editor: AnnotationEditorWindowController? { delegate as? AnnotationEditorWindowController }

        // Not in the main menu: a menu item knows one key for +, but where
        // that key is depends on the keyboard.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            editor?.zoom(with: event) == true || super.performKeyEquivalent(with: event)
        }

        /// A scroll view that overrides `scrollWheel` loses the smooth
        /// scrolling AppKit does off the main thread.
        override func sendEvent(_ event: NSEvent) {
            if event.type == .scrollWheel, editor?.zoom(with: event) == true { return }
            super.sendEvent(event)
        }

        override func close() {
            if let editor {
                editor.requestClose()
            } else {
                super.close()
            }
        }

        fileprivate func closeNow() {
            super.close()
        }
    }
}
