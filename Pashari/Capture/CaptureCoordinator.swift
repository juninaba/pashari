import AppKit

final class CaptureCoordinator {
    var onRecordingChange: ((Bool) -> Void)?
    var onActivityChange: (() -> Void)?
    var onCaptureBegin: (() -> Void)?
    var onCaptureEnd: (() -> Void)?
    var onNewThumbnail: (() -> Void)?
    weak var pinController: PinnedScreenshotController?

    private let thumbnailController: ThumbnailController
    private let ensurePermission: @MainActor () -> Bool
    private let playShutterSound: @MainActor () -> Void
    private let makeRecordingSession: @MainActor (CaptureStorage) -> AreaRecordingSession
    private let makeWindowRecordingSession: @MainActor (CaptureStorage) -> WindowRecordingSession
    private let makeFullscreenRecordingSession: @MainActor (CaptureStorage) -> FullscreenRecordingSession
    private var runningActivity: CaptureActivity? {
        didSet { onActivityChange?() }
    }
    private var recordingSession: (any RecordingSession)?
    private var recordingTask: Task<Void, Never>?

    var isRecording: Bool { recordingSession?.isRecording == true }

    var blockingActivity: CaptureActivity? {
        NSApp.modalWindow == nil ? runningActivity : .showingDialog
    }

    var canCapture: Bool { blockingActivity == nil }
    var canRecordArea: Bool { canRecord(AreaRecordingSession.self) }
    var canRecordWindow: Bool { canRecord(WindowRecordingSession.self) }
    var canRecordFullscreen: Bool { canRecord(FullscreenRecordingSession.self) }

    private func canRecord<Session: RecordingSession>(_: Session.Type) -> Bool {
        (recordingSession as? Session)?.canAdvance ?? canCapture
    }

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

    func captureScrollingArea() {
        run(as: .capturingScrollingArea) { [weak self] in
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

    @discardableResult
    func recordArea() -> Task<Void, Never>? {
        if let session = recordingSession as? AreaRecordingSession {
            session.advance()
            return nil
        }
        return startRecording { [self] storage in
            let session = makeRecordingSession(storage)
            session.onChoosingChange = { [weak self] in self?.onActivityChange?() }
            return session
        }
    }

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
        let task = start(.preparingToRecord, onError: {
            ErrorAlert.show($0, title: String(localized: "The recording could not be made"))
        }) { [self] in
            let session = makeSession(thumbnailController.storage)
            session.onRecordingChange = { [weak self] isRecording in
                if isRecording { self?.runningActivity = .recording }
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

    func finishRecording() async {
        guard isRecording else { return }
        stopRecording()
        await recordingTask?.value
    }

    @discardableResult
    func run(
        as activity: CaptureActivity = .takingScreenshot,
        _ capture: @escaping () async throws -> Screenshot?
    ) -> Task<Void, Never>? {
        start(activity, onError: {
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

    @discardableResult
    func runTextCapture(
        readCodes: @escaping (CGImage) async throws -> [String] = QRCodeReader.read,
        recognize: @escaping (CGImage) async throws -> String? = TextRecognizer.recognize,
        copyText: ((String) -> Bool)? = nil,
        showFeedback: @escaping (TextCaptureFeedback) -> Void = { $0.show() },
        _ capture: @escaping () async throws -> Screenshot?
    ) -> Task<Void, Never>? {
        start(.takingScreenshot, onError: { _ in showFeedback(.captureFailed) }) { [self] in
            guard let screenshot = try await capture() else { return }
            runningActivity = .readingText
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
                Log.capture.error("QR code reading failed: \(error.logCode, privacy: .public)")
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
                Log.capture.error("Text recognition failed: \(error.logCode, privacy: .public)")
                showFeedback(.recognitionFailed)
            }
        }
    }

    private func start(
        _ activity: CaptureActivity,
        onError: @escaping (Error) -> Void,
        _ capture: @escaping () async throws -> Void
    ) -> Task<Void, Never>? {
        if let blockingActivity {
            Log.capture.info("Ignored a capture request: \(String(describing: blockingActivity), privacy: .public)")
            return nil
        }
        runningActivity = activity
        guard ensurePermission() else {
            runningActivity = nil
            Log.capture.info("Stopped: no Screen Recording permission")
            return nil
        }
        Log.capture.info("Capture started")
        TextCaptureFeedback.dismiss()
        onCaptureBegin?()

        return Task {
            defer {
                runningActivity = nil
                onCaptureEnd?()
            }
            do {
                try await capture()
            } catch {
                Log.capture.error("Capture failed: \(error.logCode, privacy: .public)")
                onError(error)
            }
        }
    }
}
