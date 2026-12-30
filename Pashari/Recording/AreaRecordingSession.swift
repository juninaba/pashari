import AppKit
import AVFoundation

struct RecordingArea {
    let screen: NSScreen
    let rect: CGRect
}

final class AreaRecordingSession: RecordingSession {
    var onRecordingChange: ((Bool) -> Void)? {
        get { runner.onRecordingChange }
        set { runner.onRecordingChange = newValue }
    }

    var onChoosingChange: (() -> Void)?

    var isRecording: Bool { runner.isRecording }
    var canAdvance: Bool { confirmableArea != nil || runner.canStop }

    private let storage: CaptureStorage
    private let rememberArea: @MainActor (RecordingArea) -> Void
    private let readFormat: @MainActor () -> RecordingFormat
    private let setFormat: @MainActor (RecordingFormat) -> Void
    private let readAudio: @MainActor () -> RecordingAudio
    private let setSystemAudio: @MainActor (Bool) -> Void
    private let setMicrophone: @MainActor (Bool) -> Void
    private var format: RecordingFormat
    private var audio: RecordingAudio
    private let microphoneAuthorizationStatus: @MainActor () -> AVAuthorizationStatus
    private let requestMicrophoneAccess: @MainActor () async -> Bool
    private let showMicrophoneDeniedAlert: @MainActor () -> Bool
    private let resolveMicrophonePermission: @MainActor () async -> MicrophonePermission.RecordingDecision
    private let controls = RecordingControlPanel()
    private lazy var runner = RecordingRunner(controls: controls)

    private var editor: RecordingFrameEditor
    private var overlays: [(panel: OverlayPanel, view: RecordingAreaView, screen: NSScreen)] = []
    private var choice: CheckedContinuation<RecordingArea?, Never>?
    private var spaceObserver: SpaceChangeObserver?
    private var formatObserver: NSObjectProtocol?
    private var audioObserver: NSObjectProtocol?
    private var isRequestingMicrophonePermission = false

    init(
        storage: CaptureStorage,
        remembered: (displayID: CGDirectDisplayID, rect: CGRect)? = Preferences.recordingArea(),
        rememberArea: @escaping @MainActor (RecordingArea) -> Void = { area in
            if let displayID = area.screen.displayID {
                Preferences.setRecordingArea(area.rect, onDisplay: displayID)
            }
        },
        readFormat: @escaping @MainActor () -> RecordingFormat = { Preferences.recordingFormat() },
        setFormat: @escaping @MainActor (RecordingFormat) -> Void = { Preferences.setRecordingFormat($0) },
        readAudio: @escaping @MainActor () -> RecordingAudio = { Preferences.recordingAudio() },
        setSystemAudio: @escaping @MainActor (Bool) -> Void = { Preferences.setRecordSystemAudio($0) },
        setMicrophone: @escaping @MainActor (Bool) -> Void = { Preferences.setRecordMicrophone($0) },
        microphoneAuthorizationStatus: @escaping @MainActor () -> AVAuthorizationStatus = {
            MicrophonePermission.authorizationStatus()
        },
        requestMicrophoneAccess: @escaping @MainActor () async -> Bool = {
            await AVCaptureDevice.requestAccess(for: .audio)
        },
        showMicrophoneDeniedAlert: @escaping @MainActor () -> Bool = {
            MicrophonePermission.showInstructions(cancelOverlays: false)
        },
        resolveMicrophonePermission: @escaping @MainActor () async -> MicrophonePermission.RecordingDecision = {
            await MicrophonePermission.resolveForRecording()
        }
    ) {
        self.storage = storage
        self.rememberArea = rememberArea
        self.readFormat = readFormat
        self.setFormat = setFormat
        self.readAudio = readAudio
        self.setSystemAudio = setSystemAudio
        self.setMicrophone = setMicrophone
        self.format = readFormat()
        self.audio = readAudio()
        self.microphoneAuthorizationStatus = microphoneAuthorizationStatus
        self.requestMicrophoneAccess = requestMicrophoneAccess
        self.showMicrophoneDeniedAlert = showMicrophoneDeniedAlert
        self.resolveMicrophonePermission = resolveMicrophonePermission
        let screens = NSScreen.screens
        if
            let remembered,
            let index = screens.firstIndex(where: { $0.displayID == remembered.displayID }),
            CGRect(origin: .zero, size: screens[index].frame.size).contains(remembered.rect),
            RecordingFrameEditor.isLargeEnough(remembered.rect)
        {
            editor = RecordingFrameEditor(frame: .init(screen: index, rect: remembered.rect))
        } else {
            editor = RecordingFrameEditor()
        }
    }

    func run() async throws -> Recording? {
        guard let area = await choose() else { return nil }
        let chosenFormat = format
        let chosenAudio = chosenFormat.supportsAudio ? audio : .none
        if chosenAudio.microphone {
            controls.orderOut(nil)
        }
        guard let resolvedAudio = await MicrophonePermission.resolveAudio(
            chosenAudio,
            using: resolveMicrophonePermission
        ) else {
            controls.orderOut(nil)
            return nil
        }
        rememberArea(area)
        return try await record(area, audio: resolvedAudio, format: chosenFormat)
    }

    func advance() {
        if choice != nil {
            confirm()
        } else if isRecording {
            stop()
        }
    }

    func stop() {
        runner.stop()
    }

    private func choose() async -> RecordingArea? {
        await withCheckedContinuation { continuation in
            choice = continuation
            showOverlays()
            onChoosingChange?()
        }
    }

    private func showOverlays() {
        for (index, screen) in NSScreen.screens.enumerated() {
            let panel = OverlayPanel(screen: screen)
            let bounds = CGRect(origin: .zero, size: screen.frame.size)
            let view = RecordingAreaView(frame: bounds)
            view.autoresizingMask = [.width, .height]
            view.region = { [weak self] point in
                self?.editor.region(at: point, on: index) ?? .outside
            }
            view.onMouseDown = { [weak self] point in
                self?.editor.begin(at: point, on: index, in: bounds)
                self?.showFrame()
            }
            view.onMouseDragged = { [weak self] point in
                self?.editor.move(to: point)
                self?.showFrame()
            }
            view.onMouseUp = { [weak self] in
                self?.editor.end()
                self?.showFrame()
            }
            view.controlsCursor = { [weak self] in self?.controls.cursorUnderPointer }
            view.onRecord = { [weak self] in self?.confirm() }
            view.onCancel = { [weak self] in self?.finishChoosing(with: nil) }
            panel.onCancel = view.onCancel
            panel.contentView = view
            panel.makeFirstResponder(view)
            panel.orderFrontRegardless()
            overlays.append((panel, view, screen))
        }

        format = readFormat()
        audio = readAudio()
        controls.format = format
        controls.audio = audio
        controls.onSelectFormat = { [weak self] in self?.selectFormat($0) }
        controls.onToggleSystemAudio = { [weak self] in self?.toggleSystemAudio() }
        controls.onToggleMicrophone = { [weak self] in self?.toggleMicrophone() }
        controls.onRecord = { [weak self] in self?.confirm() }
        controls.onCancel = { [weak self] in self?.finishChoosing(with: nil) }
        formatObserver = NotificationCenter.default.addObserver(
            forName: Preferences.recordingFormatDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncFormatFromPreferences()
            }
        }
        audioObserver = NotificationCenter.default.addObserver(
            forName: Preferences.recordingAudioDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncAudioFromPreferences()
            }
        }
        showFrame()
        OverlayPanel.focus(overlays.map(\.panel))
        spaceObserver = SpaceChangeObserver { [weak self] in
            guard let self, choice != nil, !isRequestingMicrophonePermission else { return }
            OverlayPanel.focus(overlays.map(\.panel))
        }
        Log.selection.info("Recording area overlay shown on \(self.overlays.count) screen(s)")
    }

    private func syncFormatFromPreferences() {
        guard choice != nil else { return }
        format = readFormat()
        controls.format = format
    }

    private func syncAudioFromPreferences() {
        guard choice != nil else { return }
        audio = readAudio()
        controls.audio = audio
    }

    private func selectFormat(_ newFormat: RecordingFormat) {
        guard choice != nil, !isRequestingMicrophonePermission, format != newFormat else { return }
        format = newFormat
        controls.format = newFormat
        setFormat(newFormat)
    }

    private func toggleSystemAudio() {
        guard choice != nil, !isRequestingMicrophonePermission, format.supportsAudio else { return }
        let enabled = !audio.systemAudio
        audio.systemAudio = enabled
        controls.audio = audio
        setSystemAudio(enabled)
    }

    private func toggleMicrophone() {
        guard choice != nil, !isRequestingMicrophonePermission, format.supportsAudio else { return }
        if audio.microphone {
            audio.microphone = false
            controls.audio = audio
            setMicrophone(false)
            return
        }
        switch microphoneAuthorizationStatus() {
        case .authorized:
            audio.microphone = true
            controls.audio = audio
            setMicrophone(true)
        case .notDetermined:
            isRequestingMicrophonePermission = true
            temporarilyHideChoosingUI()
            Task { [weak self] in
                guard let self else { return }
                let granted = await requestMicrophoneAccess()
                isRequestingMicrophonePermission = false
                guard choice != nil else { return }
                if NSApp.modalWindow != nil {
                    finishChoosing(with: nil)
                    return
                }
                format = readFormat()
                audio = readAudio()
                if granted {
                    audio.microphone = true
                    setMicrophone(true)
                }
                restoreChoosingUI()
            }
        case .denied, .restricted:
            isRequestingMicrophonePermission = true
            temporarilyHideChoosingUI()
            let openedSettings = showMicrophoneDeniedAlert()
            isRequestingMicrophonePermission = false
            guard choice != nil else { return }
            if openedSettings || NSApp.modalWindow != nil {
                finishChoosing(with: nil)
            } else {
                format = readFormat()
                audio = readAudio()
                restoreChoosingUI()
            }
        @unknown default:
            break
        }
    }

    private func temporarilyHideChoosingUI() {
        overlays.forEach { $0.panel.orderOut(nil) }
        controls.orderOut(nil)
        NSCursor.arrow.set()
    }

    private func restoreChoosingUI() {
        overlays.forEach { $0.panel.orderFrontRegardless() }
        controls.format = format
        controls.audio = audio
        showFrame()
        OverlayPanel.focus(overlays.map(\.panel))
    }

    private func showFrame() {
        for (index, overlay) in overlays.enumerated() {
            overlay.view.frameRect = editor.frame?.screen == index ? editor.frame?.rect : nil
        }
        guard let frame = editor.frame else {
            controls.orderOut(nil)
            return
        }
        let screen = overlays[frame.screen].screen
        controls.show(.adjusting(frame.rect.size))
        controls.place(nextTo: Self.onScreenRect(frame.rect, on: screen), on: screen)
    }

    private var confirmableArea: RecordingArea? {
        guard
            choice != nil,
            !isRequestingMicrophonePermission,
            !editor.isDragging,
            let frame = editor.frame,
            RecordingFrameEditor.isLargeEnough(frame.rect)
        else { return nil }
        return RecordingArea(screen: overlays[frame.screen].screen, rect: frame.rect)
    }

    private func confirm() {
        guard let confirmableArea else { return }
        finishChoosing(with: confirmableArea)
    }

    private func finishChoosing(with area: RecordingArea?) {
        guard let choice else { return }
        self.choice = nil
        Log.selection.info("Recording area \(area == nil ? "cancelled" : "chosen", privacy: .public)")

        spaceObserver?.stop()
        spaceObserver = nil
        if let formatObserver {
            NotificationCenter.default.removeObserver(formatObserver)
            self.formatObserver = nil
        }
        if let audioObserver {
            NotificationCenter.default.removeObserver(audioObserver)
            self.audioObserver = nil
        }
        overlays.forEach { $0.panel.orderOut(nil) }
        overlays.removeAll()
        if area == nil {
            controls.orderOut(nil)
        }
        NSCursor.arrow.set()
        onChoosingChange?()
        choice.resume(returning: area)
    }

    private func record(_ area: RecordingArea, audio: RecordingAudio, format: RecordingFormat) async throws -> Recording? {
        let screen = area.screen
        let overlay = OverlayPanel(screen: screen)
        overlay.ignoresMouseEvents = true
        overlay.contentView = RecordedAreaOverlayView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            area: area.rect
        )
        let anchor = (rect: Self.onScreenRect(area.rect, on: screen), screen: screen)
        return try await runner.record(
            storage: storage,
            format: format,
            barAnchor: anchor,
            overlay: overlay,
            makeRecorder: { [runner] url, onStart, onFailure in
                let filter = try await ScreenCapturer.recordingFilter(for: screen)
                guard !runner.hasEnded else { return nil }
                return try ScreenRecorder(
                    area: area.rect,
                    filter: filter,
                    url: url,
                    audio: audio,
                    onStart: onStart,
                    onFailure: onFailure
                )
            }
        )
    }

    private static func onScreenRect(_ rect: CGRect, on screen: NSScreen) -> CGRect {
        CGRect(
            x: screen.frame.minX + rect.minX,
            y: screen.frame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }
}
