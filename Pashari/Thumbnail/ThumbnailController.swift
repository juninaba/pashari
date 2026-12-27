import AppKit

final class ThumbnailController {
    static let feedbackDuration: Duration = .milliseconds(800)

    /// Called when the user asks to annotate a screenshot. The thumbnail is
    /// already gone by then; the editor takes over.
    var onAnnotate: ((Screenshot, _ removingBackground: Bool) -> Void)?

    /// Hands the working capture and its display to the pin controller.
    var onPin: ((PendingCapture, CGDirectDisplayID) -> Void)?

    /// Called when the user asks to play a recording. The thumbnail is
    /// already gone by then, but not its file: the player takes it over.
    var onPlay: ((Recording) -> Void)?

    private final class Entry {
        let capture: PendingCapture
        var card: ThumbnailCardView?
        var previewTask: Task<Void, Never>?
        var encodeTask: Task<Void, Never>?
        var hasReportedBackgroundError = false
        var shouldStartFeedbackTimer = false
        var isDelivered: Bool { card?.showsFeedback == true }
        /// The display the thumbnail is on. Not an `NSScreen`: that describes
        /// the display as it was when the thumbnail appeared, and says
        /// nothing useful once the display is unplugged. The ID can be
        /// looked up among the screens there are now.
        var displayID: CGDirectDisplayID

        init(capture: PendingCapture, displayID: CGDirectDisplayID) {
            self.capture = capture
            self.displayID = displayID
        }
    }

    /// Newest first.
    private var entries: [Entry] = []
    /// One window for each display with thumbnails on it.
    private var panels: [CGDirectDisplayID: ThumbnailPanel] = [:]
    let storage: CaptureStorage
    let pasteboard: NSPasteboard
    private let saveDirectory: @MainActor () -> URL?
    private let showError: @MainActor (Error, String) -> Void
    private let recognizeText: (CGImage) async throws -> String?
    private let showTextFeedback: @MainActor (TextCaptureFeedback) -> Void

    struct ClipboardRequest: Equatable {
        fileprivate let id: UInt64
        fileprivate let initialChangeCount: Int
    }

    private var capturesBeingDelivered: Set<ObjectIdentifier> = []
    private var latestClipboardRequest: UInt64 = 0

    /// Includes captures waiting for room in the visible stack.
    var hasPendingCaptures: Bool { entries.contains { !$0.isDelivered } }
    var pendingCount: Int { entries.count { !$0.isDelivered } }

    /// The visible pending captures. Newest first. Only tests use it.
    var cards: [ThumbnailCardView] {
        entries.compactMap(\.card).filter { $0.superview != nil && !$0.showsFeedback }
    }

    init(
        storage: CaptureStorage = .current,
        saveDirectory: @escaping @MainActor () -> URL? = { SaveFolder.resolve() },
        showError: @escaping @MainActor (Error, String) -> Void = { ErrorAlert.show($0, title: $1) },
        pasteboard: NSPasteboard = .general,
        recognizeText: @escaping (CGImage) async throws -> String? = TextRecognizer.recognize,
        showTextFeedback: @escaping @MainActor (TextCaptureFeedback) -> Void = { $0.show() }
    ) {
        self.storage = storage
        self.saveDirectory = saveDirectory
        self.showError = showError
        self.pasteboard = pasteboard
        self.recognizeText = recognizeText
        self.showTextFeedback = showTextFeedback
        _ = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensDidChange() }
        }
    }

    func show(_ screenshot: Screenshot) {
        show(screenshot, onDisplay: Self.targetDisplayID(for: screenshot.screenFrame))
    }

    func show(_ screenshot: Screenshot, onDisplay displayID: CGDirectDisplayID) {
        show(PendingCapture(screenshot: screenshot, storage: storage), onDisplay: displayID)
    }

    /// With no screen at hand, say just after its display was unplugged,
    /// the recording waits for one, as restored captures do.
    func show(_ recording: Recording) {
        show(recording, onDisplay: (NSScreen.underMouse ?? NSScreen.main)?.displayID ?? CGMainDisplayID())
    }

    func show(_ recording: Recording, onDisplay displayID: CGDirectDisplayID) {
        show(PendingCapture(recording: recording), onDisplay: displayID)
    }

    func show(_ capture: PendingCapture, onDisplay displayID: CGDirectDisplayID) {
        entries.insert(Entry(capture: capture, displayID: displayID), at: 0)
        layout()
    }

    func restore(_ files: [URL]) throws {
        let displayID = (NSScreen.underMouse ?? NSScreen.main)?.displayID ?? CGMainDisplayID()
        var recovered: [Entry] = []
        var failure: Error?
        for file in files {
            do {
                let capture = try PendingCapture(restoring: file, storage: storage)
                recovered.append(Entry(capture: capture, displayID: displayID))
            } catch {
                failure = error
            }
        }
        entries.append(contentsOf: recovered.sorted { $0.capture.capturedAt > $1.capture.capturedAt })
        layout()
        if let failure { throw failure }
    }

    private func makeCard(for entry: Entry, on screen: NSScreen) -> ThumbnailCardView {
        let capture = entry.capture
        let card = ThumbnailCardView(
            imageSize: capture.pointSize,
            isCutout: capture.isCutout,
            duration: capture.recordingDuration,
            recordingFormat: capture.recordingFormat,
            canPlay: capture.recording != nil
        )
        card.onCopy = { [weak self] in self?.copy(capture) }
        card.onSave = { [weak self] in self?.save(capture) }
        card.onAnnotate = { [weak self] in self?.annotate(capture) }
        if capture.kind == .screenshot {
            card.onCopyText = { [weak self] in self?.copyText(capture) }
            card.onRemoveBackground = { [weak self] in self?.annotate(capture, removingBackground: true) }
            card.onPin = { [weak self] in self?.pin(capture) }
        }
        card.onPlay = { [weak self] in self?.play(capture) }
        card.onClose = { [weak self] in self?.close(capture) }
        card.previewView.fileURL = { [weak self] in
            guard self?.capturesBeingDelivered.contains(ObjectIdentifier(capture)) == false else { return nil }
            return capture.readyFileURL
        }
        card.previewView.onDrop = { [weak self] in
            if let url = capture.readyFileURL {
                self?.storage.recordDelivery(of: url)
                capture.removeSourceVideoAfterDelivery()
            }
            self?.dismiss(capture, keepingFile: true)
        }
        card.setActionsEnabled(!capturesBeingDelivered.contains(ObjectIdentifier(capture)))

        // Keep Retina detail when a display change moves this card to another screen.
        let maxPixelSize = Int(ThumbnailLayout.maximumPreviewSize.width * max(2, screen.backingScaleFactor))
        let part = ThumbnailLayout.previewedPart(of: capture.pointSize)
        let isEncodingGIF = capture.isPreparingGIF
        entry.previewTask = Task { [weak self, weak card] in
            do {
                try Task.checkCancellation()
                let image = try await capture.thumbnail(of: part, maxPixelSize: maxPixelSize)
                guard !Task.isCancelled else { return }
                card?.show(image)
            } catch {
                guard !Task.isCancelled, card != nil else { return }
                // Let the GIF conversion task handle recovery or report one error.
                if isEncodingGIF { return }
                self?.reportBackgroundError(error, title: String(localized: "The screenshot could not be opened"), for: entry)
            }
        }
        if isEncodingGIF {
            let previewTask = entry.previewTask
            card.setConvertingGIF(true)
            entry.encodeTask = Task { [weak self, weak card] in
                do {
                    _ = try await capture.fileURL()
                    guard !Task.isCancelled else { return }
                    card?.setConvertingGIF(false)
                    await previewTask?.value
                    if let card, !Task.isCancelled, !card.hasPicture {
                        if let image = try? await capture.gifThumbnail(of: part, maxPixelSize: maxPixelSize),
                           !Task.isCancelled {
                            card.show(image)
                        }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard
                        !Task.isCancelled,
                        let self,
                        self.entries.contains(where: { $0.capture === capture })
                    else { return }
                    card?.setConvertingGIF(false)
                    self.reportBackgroundError(
                        error,
                        title: String(localized: "The recording could not be converted to GIF"),
                        for: entry
                    )
                }
            }
        }
        return card
    }

    // MARK: - Actions

    func beginClipboardRequest() -> ClipboardRequest {
        latestClipboardRequest &+= 1
        return ClipboardRequest(id: latestClipboardRequest, initialChangeCount: pasteboard.changeCount)
    }

    func isCurrentClipboardRequest(_ request: ClipboardRequest) -> Bool {
        request.id == latestClipboardRequest && pasteboard.changeCount == request.initialChangeCount
    }

    private func copy(_ capture: PendingCapture) {
        guard !capturesBeingDelivered.contains(ObjectIdentifier(capture)) else { return }
        let request = beginClipboardRequest()
        let message = String(localized: "Copied")
        switch capture.kind {
        case .screenshot:
            deliver(capture, message: message, errorTitle: String(localized: "The screenshot could not be copied")) { capture in
                let file = try await capture.file()
                guard request.id == self.latestClipboardRequest else { return false }
                try Clipboard.copy(pngData: file.data, to: self.pasteboard)
                return true
            }
        case .recording:
            // The file itself goes on the clipboard, so it must stay until
            // it has been pasted: until Pashari quits, as after a drop.
            deliver(
                capture,
                message: message,
                keepingFile: true,
                errorTitle: String(localized: "The recording could not be copied")
            ) { capture in
                let url = try await capture.fileURL()
                guard request.id == self.latestClipboardRequest else { return false }
                guard Clipboard.copy(fileURL: url, to: self.pasteboard) else {
                    throw CaptureError.cannotWriteClipboard
                }
                self.storage.recordDelivery(of: url)
                capture.removeSourceVideoAfterDelivery()
                return true
            }
        }
    }

    private func copyText(_ capture: PendingCapture) {
        guard
            capture.kind == .screenshot,
            capturesBeingDelivered.insert(ObjectIdentifier(capture)).inserted
        else { return }
        let request = beginClipboardRequest()
        updateActions(for: capture)
        Task {
            defer {
                capturesBeingDelivered.remove(ObjectIdentifier(capture))
                updateActions(for: capture)
            }
            let image: CGImage
            do {
                image = try await capture.screenshot().image
            } catch {
                guard
                    entries.contains(where: { $0.capture === capture }),
                    isCurrentClipboardRequest(request)
                else { return }
                Log.thumbnail.error("Could not load screenshot for text recognition: \(error.localizedDescription, privacy: .public)")
                showError(error, String(localized: "The screenshot could not be opened"))
                return
            }
            guard
                entries.contains(where: { $0.capture === capture }),
                isCurrentClipboardRequest(request)
            else { return }
            let text: String?
            do {
                text = try await recognizeText(image)
            } catch {
                guard
                    entries.contains(where: { $0.capture === capture }),
                    isCurrentClipboardRequest(request)
                else { return }
                Log.thumbnail.error("Text recognition failed: \(error.localizedDescription, privacy: .public)")
                showTextFeedback(.recognitionFailed)
                return
            }
            guard
                entries.contains(where: { $0.capture === capture }),
                isCurrentClipboardRequest(request)
            else { return }
            guard let text else {
                showTextFeedback(.noText)
                return
            }
            showTextFeedback(Clipboard.copy(text: text, to: pasteboard) ? .copied : .copyFailed)
        }
    }

    private func save(_ capture: PendingCapture) {
        guard
            !capturesBeingDelivered.contains(ObjectIdentifier(capture)),
            let directory = saveDirectory()
        else { return }
        let message = String(localized: "Saved")
        switch capture.kind {
        case .screenshot:
            deliver(capture, message: message, errorTitle: String(localized: "The screenshot could not be saved")) { capture in
                let file = try await capture.file()
                _ = try await ScreenshotWriter.write(
                    file.data,
                    in: directory,
                    named: file.url.lastPathComponent
                )
                return true
            }
        case .recording:
            deliver(capture, message: message, errorTitle: String(localized: "The recording could not be saved")) { capture in
                _ = try await RecordingFiles.move(try await capture.fileURL(), into: directory)
                return true
            }
        }
    }

    /// Right after a capture the PNG may still be encoding. Clicks on Copy
    /// or Save in that time are ignored while the first one waits, so that
    /// a double-click does not save the same screenshot twice.
    private func deliver(
        _ capture: PendingCapture,
        message: String,
        keepingFile: Bool = false,
        errorTitle: String,
        to output: @escaping (PendingCapture) async throws -> Bool
    ) {
        guard capturesBeingDelivered.insert(ObjectIdentifier(capture)).inserted else { return }
        updateActions(for: capture)
        if capture.recordingFormat == .gif, capture.readyFileURL == nil,
           let entry = entries.first(where: { $0.capture === capture }) {
            entry.card?.setConvertingGIF(true)
        }
        Task {
            defer {
                capturesBeingDelivered.remove(ObjectIdentifier(capture))
                updateActions(for: capture)
            }
            do {
                if try await output(capture) {
                    complete(capture, keepingFile: keepingFile, message: message)
                } else if capture.recordingFormat == .gif,
                          capture.readyFileURL != nil,
                          let entry = entries.first(where: { $0.capture === capture }) {
                    entry.card?.setConvertingGIF(false)
                }
            } catch {
                if capture.recordingFormat == .gif,
                   let entry = entries.first(where: { $0.capture === capture }) {
                    entry.hasReportedBackgroundError = true
                    entry.card?.setConvertingGIF(false)
                }
                showError(error, errorTitle)
            }
        }
    }

    private func reportBackgroundError(_ error: Error, title: String, for entry: Entry) {
        guard
            !entry.hasReportedBackgroundError,
            !capturesBeingDelivered.contains(ObjectIdentifier(entry.capture))
        else { return }
        entry.hasReportedBackgroundError = true
        showError(error, title)
    }

    private func complete(_ capture: PendingCapture, keepingFile: Bool, message: String) {
        guard let entry = entries.first(where: { $0.capture === capture }), let card = entry.card else {
            dismiss(capture, keepingFile: keepingFile)
            return
        }
        entry.previewTask?.cancel()
        entry.previewTask = nil
        entry.encodeTask?.cancel()
        entry.encodeTask = nil
        card.showFeedback(CaptureFeedbackView(message: message))
        entry.shouldStartFeedbackTimer = true
        if !keepingFile {
            Task { await capture.removeFile() }
        }
        layout()
    }

    private func play(_ capture: PendingCapture) {
        guard
            !capturesBeingDelivered.contains(ObjectIdentifier(capture)),
            let recording = capture.recording
        else { return }
        capture.cancelPreparing()
        dismiss(capture, keepingFile: true)
        onPlay?(recording)
    }

    private func pin(_ capture: PendingCapture) {
        guard
            let onPin,
            !capturesBeingDelivered.contains(ObjectIdentifier(capture)),
            let entry = entries.first(where: { $0.capture === capture })
        else { return }
        dismiss(capture, keepingFile: true)
        onPin(capture, entry.displayID)
    }

    private func annotate(_ capture: PendingCapture, removingBackground: Bool = false) {
        guard let onAnnotate, capturesBeingDelivered.insert(ObjectIdentifier(capture)).inserted else { return }
        updateActions(for: capture)
        Task {
            defer {
                capturesBeingDelivered.remove(ObjectIdentifier(capture))
                updateActions(for: capture)
            }
            do {
                let screenshot = try await capture.screenshot()
                // The thumbnail may have been closed while its PNG was loading.
                guard entries.contains(where: { $0.capture === capture }) else { return }
                dismiss(capture)
                onAnnotate(screenshot, removingBackground)
            } catch {
                guard entries.contains(where: { $0.capture === capture }) else { return }
                showError(error, String(localized: "The screenshot could not be opened"))
            }
        }
    }

    private func updateActions(for capture: PendingCapture) {
        let entry = entries.first { $0.capture === capture && !$0.isDelivered }
        entry?.card?.setActionsEnabled(!capturesBeingDelivered.contains(ObjectIdentifier(capture)))
    }

    private func close(_ capture: PendingCapture) {
        guard !capturesBeingDelivered.contains(ObjectIdentifier(capture)) else { return }
        dismiss(capture)
    }

    /// Removes the thumbnail, and its temporary file unless `keepingFile`:
    /// after a drag and drop the receiving app may still need the file.
    private func dismiss(_ capture: PendingCapture, keepingFile: Bool = false) {
        guard let index = entries.firstIndex(where: { $0.capture === capture }) else { return }
        let entry = entries.remove(at: index)
        if let card = entry.card {
            panels[entry.displayID]?.stackView.dismiss(card)
        }
        release(entry)
        if !keepingFile {
            Task { await capture.removeFile() }
        }
        layout()
    }

    // MARK: - Layout

    /// Lets go of the card and its preview image. The PNG stays.
    private func release(_ entry: Entry) {
        entry.previewTask?.cancel()
        entry.previewTask = nil
        entry.encodeTask?.cancel()
        entry.encodeTask = nil
        entry.card = nil
    }

    private func needsCard(_ entry: Entry) -> Bool {
        entry.isDelivered
            || entry.card?.isShowingMenu == true
            || capturesBeingDelivered.contains(ObjectIdentifier(entry.capture))
    }

    /// Piles the thumbnails up in the bottom-left corner of their screen,
    /// newest in front; spread out, the older ones stand in a column above the
    /// newest. Captures there is no room for in it wait off-screen.
    /// Their cards and preview images are released; the PNG stays.
    private func layout() {
        moveOffMissingDisplays()
        let groups = Dictionary(grouping: entries, by: \.displayID)
        for (displayID, panel) in panels where groups[displayID] == nil {
            if let screen = Self.screen(for: displayID) {
                panel.stackView.show([], pendingCount: 0, in: screen.visibleFrame)
            } else {
                panel.close()
                panels[displayID] = nil
            }
        }
        for (displayID, group) in groups {
            guard let screen = Self.screen(for: displayID) else { continue }
            // Keep a card the user just acted on in view when a new capture arrives.
            let prioritized = group.sorted { needsCard($0) && !needsCard($1) }
            let fitting = ThumbnailLayout.fittingCount(
                for: prioritized.map { ThumbnailLayout.cardSize(for: $0.capture.pointSize) },
                in: screen.visibleFrame
            )
            let visibleIDs = Set(prioritized.prefix(fitting).map(ObjectIdentifier.init))
            let visible = group.filter { visibleIDs.contains(ObjectIdentifier($0)) }
            for entry in group where !needsCard(entry) && !visibleIDs.contains(ObjectIdentifier(entry)) {
                release(entry)
            }
            for entry in visible where entry.card == nil {
                entry.card = makeCard(for: entry, on: screen)
            }
            let panel = panels[displayID] ?? makePanel(for: displayID)
            panels[displayID] = panel
            panel.stackView.show(
                visible.compactMap(\.card), pendingCount: group.count { !$0.isDelivered }, in: screen.visibleFrame
            )
            for entry in visible where entry.shouldStartFeedbackTimer {
                // A display change can leave the card waiting for room. Count
                // the notification's time from when the card can be seen.
                entry.shouldStartFeedbackTimer = false
                Task { [weak self, capture = entry.capture] in
                    try? await Task.sleep(for: Self.feedbackDuration)
                    self?.dismiss(capture, keepingFile: true)
                }
            }
        }
    }

    private func screensDidChange() {
        layout()
        Log.thumbnail.info("Displays changed: thumbnails laid out again")
    }

    private func moveOffMissingDisplays() {
        let connected = Set(NSScreen.screens.compactMap(\.displayID))
        guard
            let fallback = (NSScreen.underMouse ?? NSScreen.main ?? NSScreen.screens.first)?.displayID
        else {
            return
        }
        for index in entries.indices where !connected.contains(entries[index].displayID) {
            entries[index].displayID = fallback
        }
    }

    private func makePanel(for displayID: CGDirectDisplayID) -> ThumbnailPanel {
        let panel = ThumbnailPanel()
        panel.stackView.onEmpty = { [weak self, weak panel] in
            guard let self, let panel, self.panels[displayID] === panel else { return }
            panel.close()
            self.panels[displayID] = nil
        }
        return panel
    }

    /// The display to show a capture on: where it was taken when `captureFrame`
    /// identifies a connected screen, otherwise the fallback screen, the first
    /// connected screen, or `CGMainDisplayID()` so the capture waits until a
    /// display returns.
    static func displayID(
        for captureFrame: CGRect?,
        in screens: [(displayID: CGDirectDisplayID, frame: CGRect)],
        fallbackDisplayID: CGDirectDisplayID?
    ) -> CGDirectDisplayID {
        if let captureFrame, !captureFrame.isNull, !captureFrame.isInfinite {
            let frame = captureFrame.standardized
            if !frame.isEmpty {
                let anchor = CGPoint(x: frame.midX, y: frame.maxY - min(0.5, frame.height / 2))
                if let match = screens.first(where: { NSMouseInRect(anchor, $0.frame, false) }) {
                    return match.displayID
                }
                let overlapping = screens.compactMap { screen -> (CGDirectDisplayID, CGFloat)? in
                    let overlap = screen.frame.intersection(frame)
                    guard !overlap.isNull, !overlap.isEmpty else { return nil }
                    return (screen.displayID, overlap.width * overlap.height)
                }
                if let best = overlapping.max(by: { $0.1 < $1.1 }) {
                    return best.0
                }
            }
        }
        return fallbackDisplayID ?? screens.first?.displayID ?? CGMainDisplayID()
    }

    private static func targetDisplayID(for captureFrame: CGRect?) -> CGDirectDisplayID {
        let screens = NSScreen.screens.compactMap { screen in
            screen.displayID.map { ($0, screen.frame) }
        }
        return displayID(
            for: captureFrame,
            in: screens,
            fallbackDisplayID: (NSScreen.underMouse ?? NSScreen.main)?.displayID
        )
    }

    private static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { $0.displayID == displayID }
    }
}
