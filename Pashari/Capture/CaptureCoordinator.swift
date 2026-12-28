import AppKit

final class CaptureCoordinator {
    /// Called with true when a recording begins, and with false when it
    /// ends. The menu bar icon turns into a stop button meanwhile.
    var onRecordingChange: ((Bool) -> Void)?
    /// Called when a capture or recording starts, before it looks at the
    /// screen, and when it is over.
    var onCaptureBegin: (() -> Void)?
    var onCaptureEnd: (() -> Void)?
    /// Called in between when it leaves a new thumbnail, so not after
    /// Escape, for example.
    var onNewThumbnail: (() -> Void)?
    weak var pinController: PinnedScreenshotController?

    private let thumbnailController: ThumbnailController
    private let ensurePermission: @MainActor () -> Bool
    private let playShutterSound: @MainActor () -> Void
    private let makeRecordingSession: @MainActor (CaptureStorage) -> AreaRecordingSession
    private let makeWindowRecordingSession: @MainActor (CaptureStorage) -> WindowRecordingSession
    private let makeFullscreenRecordingSession: @MainActor (CaptureStorage) -> FullscreenRecordingSession
    private var isCapturing = false
    private var recordingSession: (any RecordingSession)?
    private var recordingTask: Task<Void, Never>?

    /// True while a recording runs, including while it prepares.
    var isRecording: Bool { recordingSession?.isRecording == true }

    init(
        thumbnailController: ThumbnailController,
        ensurePermission: @escaping @MainActor () -> Bool = { ScreenRecordingPermission.ensureGranted() },
        playShutterSound: @escaping @MainActor () -> Void = { Preferences.shutterSound().play() },
        makeRecordingSession: @escaping @MainActor (CaptureStorage) -> AreaRecordingSession = {
            AreaRecordingSession(storage: $0)
        },
        makeWindowRecordingSession: @escaping @MainActor (CaptureStorage) -> WindowRecordingSession = {
            WindowRecordingSession(storage: $0)
        },
        makeFullscreenRecordingSession: @escaping @MainActor (CaptureStorage) -> FullscreenRecordingSession = {
            FullscreenRecordingSession(storage: $0)
        }
    ) {
        self.thumbnailController = thumbnailController
        self.ensurePermission = ensurePermission
        self.playShutterSound = playShutterSound
        self.makeRecordingSession = makeRecordingSession
        self.makeWindowRecordingSession = makeWindowRecordingSession
        self.makeFullscreenRecordingSession = makeFullscreenRecordingSession
    }

    func captureFullscreen() {
        run {
            guard let screen = NSScreen.underMouse ?? NSScreen.main ?? NSScreen.screens.first else {
                throw CaptureError.displayNotFound
            }
            return try await ScreenCapturer.captureDisplay(screen)
        }
    }

    func captureArea() {
        run {
            try await Self.selectArea()?.screenshot
        }
    }

    func captureText() {
        runTextCapture {
            try await Self.selectArea()?.screenshot
        }
    }

    /// Area selection first, then the area is recorded while the user
    /// scrolls it, and the frames are joined into one tall picture.
    func captureScrollingArea() {
        run { [weak self] in
            guard let selection = try await Self.selectArea() else {
                return nil
            }
            return try await ScrollCaptureSession(pinController: self?.pinController).run(selection)
        }
    }

    private static func selectArea() async throws -> AreaSelection? {
        let frozenScreens = try await ScreenCapturer.captureAllDisplays()
        return await AreaSelectionSession().run(with: frozenScreens)
    }

    func captureWindow() {
        run {
            let windows = try await ScreenCapturer.selectableWindows()
            guard let window = await WindowSelectionSession().run(with: windows) else {
                return nil
            }
            return try await ScreenCapturer.captureWindow(window)
        }
    }

    /// The frame first, which starts where the last recording was; pressed
    /// again, recording begins, and once more, it stops. The recording
    /// then joins the screenshots' thumbnails.
    @discardableResult
    func recordArea() -> Task<Void, Never>? {
        if let session = recordingSession as? AreaRecordingSession {
            session.advance()
            return nil
        }
        return startRecording(makeRecordingSession)
    }

    /// Pick a window on screen to begin recording it; pressed again while
    /// recording, it stops. The recording then joins the thumbnails.
    @discardableResult
    func recordWindow() -> Task<Void, Never>? {
        if let session = recordingSession as? WindowRecordingSession {
            session.advance()
            return nil
        }
        return startRecording(makeWindowRecordingSession)
    }

    @discardableResult
    func recordFullscreen() -> Task<Void, Never>? {
        if let session = recordingSession as? FullscreenRecordingSession {
            session.advance()
            return nil
        }
        return startRecording(makeFullscreenRecordingSession)
    }

    private func startRecording(
        _ makeSession: @escaping @MainActor (CaptureStorage) -> any RecordingSession
    ) -> Task<Void, Never>? {
        let task = start(onError: {
            ErrorAlert.show($0, title: String(localized: "The recording could not be made"))
        }) { [self] in
            let session = makeSession(thumbnailController.storage)
            session.onRecordingChange = { [weak self] isRecording in
                self?.pinController?.isRecording = isRecording
                self?.onRecordingChange?(isRecording)
            }
            recordingSession = session
            defer {
                recordingSession = nil
                recordingTask = nil
            }
            guard let recording = try await session.run() else {
                Log.capture.info("Recording cancelled")
                return
            }
            thumbnailController.show(recording)
            onNewThumbnail?()
        }
        guard let task else { return nil }
        recordingTask = task
        return task
    }

    func stopRecording() {
        recordingSession?.stop()
    }

    /// Stops the recording, if one is running, and waits until it has
    /// joined the thumbnails.
    func finishRecording() async {
        guard isRecording else { return }
        stopRecording()
        await recordingTask?.value
    }

    /// Shared skeleton of every capture mode that ends in a screenshot.
    /// `capture` returns the screenshot, or nil when the user cancelled.
    /// Returns the task that waits for it, or nil when no capture starts.
    /// Tests pass their own `capture` and wait for the task.
    @discardableResult
    func run(_ capture: @escaping () async throws -> Screenshot?) -> Task<Void, Never>? {
        start(onError: {
            ErrorAlert.show($0, title: String(localized: "The screenshot could not be taken"))
        }) { [self] in
            guard let screenshot = try await capture() else {
                Log.capture.info("Capture cancelled")
                return
            }
            Log.capture.info("Captured \(screenshot.image.width)x\(screenshot.image.height) px")
            playShutterSound()
            thumbnailController.show(screenshot)
            onNewThumbnail?()
        }
    }

    /// Copies the contents of the QR codes in the capture, or its text when
    /// it has none.
    @discardableResult
    func runTextCapture(
        readCodes: @escaping (CGImage) async throws -> [String] = QRCodeReader.read,
        recognize: @escaping (CGImage) async throws -> String? = TextRecognizer.recognize,
        copyText: ((String) -> Bool)? = nil,
        showFeedback: @escaping (TextCaptureFeedback) -> Void = { $0.show() },
        _ capture: @escaping () async throws -> Screenshot?
    ) -> Task<Void, Never>? {
        start(onError: { _ in showFeedback(.captureFailed) }) { [self] in
            guard let screenshot = try await capture() else { return }
            let request = thumbnailController.beginClipboardRequest()
            let writeText = copyText ?? { [pasteboard = thumbnailController.pasteboard] in
                Clipboard.copy(text: $0, to: pasteboard)
            }
            do {
                let codes = try await readCodes(screenshot.image)
                guard thumbnailController.isCurrentClipboardRequest(request) else { return }
                if !codes.isEmpty {
                    let isCopied = writeText(codes.joined(separator: "\n"))
                    showFeedback(
                        isCopied ? .codesCopied(count: codes.count, link: QRCodeReader.link(in: codes)) : .copyFailed
                    )
                    return
                }
            } catch {
                Log.capture.error("QR code reading failed: \(error.localizedDescription, privacy: .public)")
            }
            do {
                guard let text = try await recognize(screenshot.image) else {
                    guard thumbnailController.isCurrentClipboardRequest(request) else { return }
                    showFeedback(.noText)
                    return
                }
                guard thumbnailController.isCurrentClipboardRequest(request) else { return }
                showFeedback(writeText(text) ? .copied : .copyFailed)
            } catch {
                guard thumbnailController.isCurrentClipboardRequest(request) else { return }
                Log.capture.error("Text recognition failed: \(error.localizedDescription, privacy: .public)")
                showFeedback(.recognitionFailed)
            }
        }
    }

    /// Shared skeleton of every capture mode: one at a time, never under a
    /// dialog, and only with the Screen Recording permission. `capture`
    /// does the work and shows its result.
    private func start(
        onError: @escaping (Error) -> Void,
        _ capture: @escaping () async throws -> Void
    ) -> Task<Void, Never>? {
        guard NSApp.modalWindow == nil else {
            Log.capture.info("Ignored: a modal dialog is open")
            return nil
        }
        guard !isCapturing else {
            Log.capture.info("Ignored: a capture is already running")
            return nil
        }
        // Set before the permission check, so that a hotkey pressed meanwhile
        // does not start a second one.
        isCapturing = true
        guard ensurePermission() else {
            isCapturing = false
            Log.capture.info("Stopped: no Screen Recording permission")
            return nil
        }
        Log.capture.info("Capture started")
        // Its button would take clicks meant for the app being captured.
        TextCaptureFeedback.dismiss()
        onCaptureBegin?()

        return Task {
            defer {
                isCapturing = false
                onCaptureEnd?()
            }
            do {
                try await capture()
            } catch {
                Log.capture.error("Capture failed: \(error.localizedDescription, privacy: .public)")
                onError(error)
            }
        }
    }
}
