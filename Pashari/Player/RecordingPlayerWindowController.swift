import AVKit
import AppKit
import SwiftUI

/// Plays a recording, dressed like the editor: the video lies as a print on
/// the dotted desk. The toolbar trims it with the yellow handles QuickTime
/// Player has, undoes and redoes trims, and copies or saves it.
///
/// Like the editor, Copy and Save close the window. Closed otherwise, the
/// recording goes back to the thumbnails, cut to what was trimmed. Until
/// then, a trim only narrows what plays, so that Undo can widen it again.
final class RecordingPlayerWindowController: NSObject, NSWindowDelegate, NSMenuItemValidation {
    /// Called once when the window closes. The argument is the recording
    /// when it still needs a home (the window was simply closed), or nil
    /// when it was copied or saved.
    var onClose: ((Recording?) -> Void)?

    let window: Window
    let model = RecordingPlayerModel()
    let playerView = AVPlayerView()
    private(set) var recording: Recording
    private var history: TrimHistory
    private var result: Recording?
    private let storage: CaptureStorage
    private let saveDirectory: @MainActor () -> URL
    private let pasteboard: NSPasteboard
    private let showError: @MainActor (Error, String) -> Void
    private var statusObservation: NSKeyValueObservation?

    private static let minimumContentWidth: CGFloat = 560
    private static let minimumVideoHeight: CGFloat = 240

    init(
        recording: Recording,
        storage: CaptureStorage,
        saveDirectory: @escaping @MainActor () -> URL = { Preferences.saveDirectory() },
        pasteboard: NSPasteboard = .general,
        showError: @escaping @MainActor (Error, String) -> Void = { ErrorAlert.show($0, title: $1) }
    ) {
        self.recording = recording
        self.storage = storage
        self.saveDirectory = saveDirectory
        self.pasteboard = pasteboard
        self.showError = showError
        model.format = recording.format
        history = TrimHistory(full: Self.wholeRange(of: recording))
        let screen = NSScreen.underMouse ?? NSScreen.main
        window = Window(
            contentRect: CGRect(
                origin: .zero,
                size: Self.initialContentSize(
                    for: recording.pointSize,
                    screenSize: screen?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
                )
            ),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.title = String(localized: "Play Recording")
        // As in the editor, the title bar takes the toolbar's colour. The
        // title still names the window in the Window menu.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = EditorStyle.header
        window.isReleasedWhenClosed = false
        window.contentMinSize = CGSize(
            width: Self.minimumContentWidth,
            height: Self.minimumVideoHeight + EditorToolbarView.height
        )
        window.delegate = self
        window.contentView = makeContentView()
        attachPlayer()
        if let screen {
            window.center(on: screen)
        } else {
            window.center()
        }
    }

    func show() {
        // A menu bar app is not the active app, so its window would open
        // behind everything else without this.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // Space plays and pauses.
        window.makeFirstResponder(playerView)
    }

    // MARK: - Trimming

    private func trim() {
        guard !model.isBusy, playerView.canBeginTrimming else { return }
        model.isBusy = true
        playerView.beginTrimming { [weak self] result in
            MainActor.assumeIsolated { self?.didTrim(result) }
        }
    }

    private func didTrim(_ result: AVPlayerViewTrimResult) {
        model.isBusy = false
        guard result == .okButton, let item = playerView.player?.currentItem else { return updateModel() }
        let start = item.reversePlaybackEndTime.isNumeric ? item.reversePlaybackEndTime : history.full.start
        let end = item.forwardPlaybackEndTime.isNumeric ? item.forwardPlaybackEndTime : history.full.end
        trim(to: CMTimeRange(start: start, end: end))
    }

    /// Keeps `range` of the recording: where the trim handles were left
    /// (tests come here directly).
    func trim(to range: CMTimeRange) {
        history.trim(to: range)
        showTrim()
    }

    @objc func undo(_ sender: Any?) {
        guard !model.isBusy, history.canUndo else { return }
        history.undo()
        showTrim()
    }

    @objc func redo(_ sender: Any?) {
        guard !model.isBusy, history.canRedo else { return }
        history.redo()
        showTrim()
    }

    /// Plays only the part trimmed to, from its start.
    private func showTrim() {
        guard let player = playerView.player, let item = player.currentItem else { return }
        let range = history.current
        item.reversePlaybackEndTime = range.start
        item.forwardPlaybackEndTime = range.end
        player.seek(to: range.start, toleranceBefore: .zero, toleranceAfter: .zero)
        updateModel()
    }

    private func updateModel() {
        model.canTrim = playerView.canBeginTrimming
        model.canUndo = history.canUndo
        model.canRedo = history.canRedo
    }

    private func attachPlayer() {
        let player = AVPlayer(url: recording.url)
        // Without the AirPlay button: the window plays, trims, and that is all.
        player.allowsExternalPlayback = false
        playerView.player = player
        // Trimming can begin once the video is ready to play.
        statusObservation = player.currentItem?.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateModel() }
        }
    }

    private func detachPlayer() {
        playerView.player?.pause()
        statusObservation = nil
        playerView.player = nil
    }

    // MARK: - Copy and Save

    // `@objc(copy:)` is the name the menu asks for. The Swift name is
    // different because every NSObject already has a `copy()` method.
    @objc(copy:) func copyRecording(_ sender: Any?) {
        // A click that `deliver` ignores must not replace the running copy.
        guard !model.isBusy else { return }
        let request = ClipboardRequest(for: pasteboard)
        deliver(errorTitle: String(localized: "The recording could not be copied")) { [self] in
            guard !history.isTrimmed else { return try await copyTrimmed(for: request) }
            let folder = recording.url.deletingLastPathComponent()
            let gifURL = recording.gifURL
            let copied: URL
            switch model.format {
            case .mp4:
                copied = recording.url
            case .gif:
                if !FileManager.default.fileExists(atPath: gifURL.path) {
                    let hadPendingMarker = CaptureStorage.isPendingGIF(in: folder)
                    CaptureStorage.setPendingGIF(true, in: folder)
                    model.exportKind = .convertingToGIF
                    model.isExporting = true
                    defer { model.isExporting = false }
                    do {
                        try await RecordingFiles.exportGIF(recording.url, to: gifURL)
                    } catch {
                        if !hadPendingMarker {
                            CaptureStorage.setPendingGIF(false, in: folder)
                        }
                        throw error
                    }
                }
                copied = gifURL
            }
            try request.checkIsCurrent()
            guard Clipboard.copy(fileURL: copied, to: pasteboard) else {
                throw CaptureError.cannotWriteClipboard
            }
            // On the clipboard, the file must stay until it is pasted: until
            // Pashari quits, as after a drop. After a crash, a GIF is taken
            // over the MP4 beside it. So a cached GIF goes before the MP4 is
            // marked as delivered, and the MP4 goes after the GIF is.
            if copied != gifURL { try? FileManager.default.removeItem(at: gifURL) }
            storage.recordDelivery(of: copied)
            CaptureStorage.setPendingGIF(false, in: folder)
            if copied == gifURL { try? FileManager.default.removeItem(at: recording.url) }
        }
    }

    /// Exports what was trimmed into a fresh delivered folder. The recording
    /// and its trims stay as they are until that file is on the clipboard,
    /// and a trimmed GIF never sits beside the untrimmed MP4 after a crash.
    private func copyTrimmed(for request: ClipboardRequest) async throws {
        let isGIF = model.format == .gif
        let folder = recording.url.deletingLastPathComponent()
        let deliveredFolder = try storage.makeCaptureDirectory()
        let delivered = deliveredFolder.appending(
            path: (isGIF ? recording.gifURL : recording.url).lastPathComponent
        )
        let hadPendingMarker = CaptureStorage.isPendingGIF(in: folder)
        var isDelivered = false
        defer {
            if !isDelivered {
                try? FileManager.default.removeItem(at: deliveredFolder)
                if !hadPendingMarker {
                    CaptureStorage.setPendingGIF(false, in: folder)
                }
            }
        }
        // Mark delivered before writing so a crash mid-export never offers
        // the staging copy beside the untouched source, and keep the selected
        // GIF format on the source folder.
        storage.recordDelivery(of: delivered)
        if isGIF { CaptureStorage.setPendingGIF(true, in: folder) }
        model.exportKind = isGIF ? .convertingToGIF : .trimming
        model.isExporting = true
        defer { model.isExporting = false }
        if isGIF {
            try await RecordingFiles.exportGIF(recording.url, range: history.current, to: delivered)
        } else {
            try await RecordingFiles.trim(recording.url, to: history.current, into: deliveredFolder)
        }
        try request.checkIsCurrent()
        guard Clipboard.copy(fileURL: delivered, to: pasteboard) else {
            throw CaptureError.cannotWriteClipboard
        }
        isDelivered = true
        try? FileManager.default.removeItem(at: folder)
    }

    @objc func saveDocument(_ sender: Any?) {
        deliver(errorTitle: String(localized: "The recording could not be saved")) { [self] in
            let folder = recording.url.deletingLastPathComponent()
            switch model.format {
            case .mp4:
                if history.isTrimmed {
                    // Cut straight into the folder: should that fail, the
                    // recording and its trims stay as they are.
                    model.exportKind = .trimming
                    model.isExporting = true
                    defer { model.isExporting = false }
                    try await RecordingFiles.trim(recording.url, to: history.current, into: saveDirectory())
                } else {
                    _ = try await RecordingFiles.move(recording.url, into: saveDirectory())
                }
            case .gif:
                let gifURL = recording.gifURL
                if !history.isTrimmed, FileManager.default.fileExists(atPath: gifURL.path) {
                    _ = try await RecordingFiles.move(gifURL, into: saveDirectory())
                } else {
                    let hadPendingMarker = CaptureStorage.isPendingGIF(in: folder)
                    CaptureStorage.setPendingGIF(true, in: folder)
                    model.exportKind = .convertingToGIF
                    model.isExporting = true
                    defer { model.isExporting = false }
                    do {
                        _ = try await RecordingFiles.exportGIF(
                            recording.url,
                            range: history.isTrimmed ? history.current : nil,
                            into: saveDirectory()
                        )
                    } catch {
                        if !hadPendingMarker {
                            CaptureStorage.setPendingGIF(false, in: folder)
                        }
                        throw error
                    }
                }
            }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func deliver(errorTitle: String, to output: @escaping () async throws -> Void) {
        guard !model.isBusy else { return }
        model.isBusy = true
        Task {
            do {
                try await output()
                window.closeNow()
            } catch is CancellationError {
                // Something newer is on the clipboard. The recording and its
                // trims stay here.
                model.isBusy = false
            } catch {
                model.isBusy = false
                showError(error, errorTitle)
            }
        }
    }

    /// The recording cut to what was trimmed. The file is cut here, once.
    /// This takes about as long as the frames kept took to record, so the
    /// toolbar shows that it is working. The player shows the recording
    /// meanwhile: the file it has open stays as it is, even once the cut
    /// takes its place.
    private func trimmedRecording() async throws -> Recording {
        let folder = recording.url.deletingLastPathComponent()
        guard history.isTrimmed else {
            if model.format == .mp4 {
                CaptureStorage.setPendingGIF(false, in: folder)
                try? FileManager.default.removeItem(at: recording.gifURL)
            }
            recording = Recording(
                url: recording.url,
                pointSize: recording.pointSize,
                duration: recording.duration,
                capturedAt: recording.capturedAt,
                format: model.format
            )
            return recording
        }
        let range = history.current
        model.exportKind = .trimming
        model.isExporting = true
        defer { model.isExporting = false }
        // Invalidate any cached untrimmed GIF before replacing the source MP4
        // so a crash or locked file can never pair the old GIF with trimmed footage.
        let hadPendingMarker = CaptureStorage.isPendingGIF(in: folder)
        if model.format == .gif {
            CaptureStorage.setPendingGIF(true, in: folder)
        }
        let hadCachedGIF = FileManager.default.fileExists(atPath: recording.gifURL.path)
        if hadCachedGIF {
            do {
                try FileManager.default.removeItem(at: recording.gifURL)
            } catch {
                if !hadPendingMarker {
                    CaptureStorage.setPendingGIF(false, in: folder)
                }
                throw error
            }
        }
        do {
            try await RecordingFiles.trim(recording.url, to: range)
        } catch {
            if !hadPendingMarker, !hadCachedGIF, recording.format != .gif {
                CaptureStorage.setPendingGIF(false, in: folder)
            }
            throw error
        }
        CaptureStorage.setPendingGIF(model.format == .gif, in: folder)
        recording = Recording(
            url: recording.url,
            pointSize: recording.pointSize,
            duration: range.duration.seconds,
            capturedAt: recording.capturedAt,
            format: model.format
        )
        history = TrimHistory(full: Self.wholeRange(of: recording))
        return recording
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard !model.isBusy else { return false }
        switch menuItem.action {
        case Selector(("undo:")): return history.canUndo
        case Selector(("redo:")): return history.canRedo
        default: return true
        }
    }

    // MARK: - Closing

    fileprivate func requestClose() {
        guard !model.isBusy else { return }
        model.isBusy = true
        Task {
            do {
                result = try await trimmedRecording()
            } catch {
                // Nothing is lost: the recording goes back as it was.
                result = recording
                showError(error, String(localized: "The recording could not be trimmed"))
            }
            window.closeNow()
        }
    }

    func windowWillClose(_ notification: Notification) {
        window.delegate = nil
        detachPlayer()
        let result = result
        self.result = nil
        let notify = onClose
        onClose = nil
        notify?(result)
    }

    final class Window: NSWindow {
        // The close button and ⌘W reach close() through performClose(_:).
        override func close() {
            if let player = delegate as? RecordingPlayerWindowController {
                player.requestClose()
            } else {
                super.close()
            }
        }

        fileprivate func closeNow() {
            super.close()
        }

        // A window answers Undo and Redo itself, from an undo manager the
        // player does not use, before its delegate is asked. Passed on,
        // ⌘Z and ⇧⌘Z reach the player's trims.
        @objc func undo(_ sender: Any?) {
            (delegate as? RecordingPlayerWindowController)?.undo(sender)
        }

        @objc func redo(_ sender: Any?) {
            (delegate as? RecordingPlayerWindowController)?.redo(sender)
        }

        override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
            if
                let player = delegate as? RecordingPlayerWindowController,
                menuItem.action == Selector(("undo:")) || menuItem.action == Selector(("redo:"))
            {
                return player.validateMenuItem(menuItem)
            }
            return super.validateMenuItem(menuItem)
        }
    }

    // MARK: - Building the window

    private func makeContentView() -> NSView {
        let toolbar = NSHostingView(
            rootView: RecordingToolbarView(
                model: model,
                onTrim: { [weak self] in self?.trim() },
                onUndo: { [weak self] in self?.undo(nil) },
                onRedo: { [weak self] in self?.redo(nil) },
                onCopy: { [weak self] in self?.copyRecording(nil) },
                onSave: { [weak self] in self?.saveDocument(nil) }
            )
        )
        playerView.controlsStyle = .inline
        let desk = RecordingDeskView(playerView: playerView, videoSize: recording.pointSize)
        let separator = NSBox()
        separator.boxType = .separator

        let container = NSView()
        for view in [desk, toolbar, separator] {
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

            desk.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            desk.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            desk.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            desk.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    private static func wholeRange(of recording: Recording) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: CMTime(seconds: recording.duration, preferredTimescale: 600))
    }

    static func initialContentSize(for videoSize: CGSize, screenSize: CGSize) -> CGSize {
        let maximum = CGSize(width: screenSize.width * 0.85, height: screenSize.height * 0.85)
        let margin = (RecordingDeskView.padding + EditorPrintView.border) * 2
        let player = RecordingDeskView.minimumPlayerSize
        let wanted = CGSize(
            width: max(videoSize.width, player.width) + margin,
            height: max(videoSize.height, player.height) + margin + EditorToolbarView.height
        )
        return CGSize(
            width: max(min(wanted.width, maximum.width), minimumContentWidth),
            height: max(min(wanted.height, maximum.height), minimumVideoHeight + EditorToolbarView.height)
        )
    }
}

/// The editor's dotted desk, with the video on it as a print: as large as
/// fits, but never larger than it was recorded, and in its own proportions.
final class RecordingDeskView: NSView {
    static let padding: CGFloat = 24
    /// Room for the player's controls, and for its trim handles. A smaller
    /// recording is shown larger, or with bars beside it.
    static let minimumPlayerSize = CGSize(width: 420, height: 236)

    private let desk = EditorDeskView()
    private let printView = NSView()
    private let videoSize: CGSize
    private let paper = CALayer()

    init(playerView: AVPlayerView, videoSize: CGSize) {
        self.videoSize = videoSize
        super.init(frame: .zero)
        addSubview(desk)

        printView.wantsLayer = true
        // A layer of its own, under the player's: AppKit leaves it alone.
        printView.layer?.addSublayer(paper)
        CALayer.withoutAnimation {
            paper.backgroundColor = ThumbnailStyle.paper
            paper.cornerRadius = 10
            paper.cornerCurve = .continuous
            paper.borderWidth = 0.5
            paper.borderColor = CGColor(gray: 0, alpha: 0.12)
            paper.shadowColor = CGColor(gray: 0, alpha: 1)
            paper.shadowOpacity = 0.3
            paper.shadowRadius = 14
            paper.shadowOffset = CGSize(width: 0, height: -6)
        }
        playerView.wantsLayer = true
        playerView.layer?.cornerRadius = 4
        playerView.layer?.masksToBounds = true
        printView.addSubview(playerView)
        addSubview(printView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("RecordingDeskView is created in code only")
    }

    override func layout() {
        super.layout()
        desk.frame = bounds
        let border = EditorPrintView.border
        let available = bounds.insetBy(dx: Self.padding + border, dy: Self.padding + border)
        let factor = min(
            1,
            available.width / max(videoSize.width, 1),
            available.height / max(videoSize.height, 1)
        )
        let video = CGSize(
            width: max((videoSize.width * factor).rounded(), min(Self.minimumPlayerSize.width, available.width), 1),
            height: max((videoSize.height * factor).rounded(), min(Self.minimumPlayerSize.height, available.height), 1)
        )
        let printSize = CGSize(width: video.width + border * 2, height: video.height + border * 2)
        printView.frame = CGRect(
            x: (bounds.midX - printSize.width / 2).rounded(),
            y: (bounds.midY - printSize.height / 2).rounded(),
            width: printSize.width,
            height: printSize.height
        )
        printView.subviews.first?.frame = CGRect(x: border, y: border, width: video.width, height: video.height)
        CALayer.withoutAnimation {
            paper.frame = printView.bounds
            // Given the shape, Core Animation does not have to work it out
            // from the pixels.
            paper.shadowPath = CGPath(roundedRect: printView.bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
        }
    }
}
