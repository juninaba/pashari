import AppKit
import ScreenCaptureKit

final class WindowRecordingSession: RecordingSession {
    var onRecordingChange: ((Bool) -> Void)? {
        get { runner.onRecordingChange }
        set { runner.onRecordingChange = newValue }
    }

    var isRecording: Bool { runner.isRecording }
    var canAdvance: Bool { runner.canStop }

    private let storage: CaptureStorage
    private let chooseWindow: @MainActor () async throws -> SCWindow?
    private let windowExists: @MainActor (CGWindowID) -> Bool
    private let format: @MainActor () -> RecordingFormat
    private let audio: @MainActor () -> RecordingAudio
    private let resolveMicrophonePermission: @MainActor () async -> MicrophonePermission.RecordingDecision
    private let runner = RecordingRunner()

    init(
        storage: CaptureStorage,
        chooseWindow: @escaping @MainActor () async throws -> SCWindow? = {
            let windows = try await ScreenCapturer.selectableWindows()
            return await WindowSelectionSession(cursor: .videoCamera).run(with: windows)
        },
        windowExists: @escaping @MainActor (CGWindowID) -> Bool = {
            ScreenCapturer.windowExists($0)
        },
        format: @escaping @MainActor () -> RecordingFormat = {
            Preferences.recordingFormat()
        },
        audio: @escaping @MainActor () -> RecordingAudio = {
            Preferences.recordingAudio()
        },
        resolveMicrophonePermission: @escaping @MainActor () async -> MicrophonePermission.RecordingDecision = {
            await MicrophonePermission.resolveForRecording()
        }
    ) {
        self.storage = storage
        self.chooseWindow = chooseWindow
        self.windowExists = windowExists
        self.format = format
        self.audio = audio
        self.resolveMicrophonePermission = resolveMicrophonePermission
    }

    func run() async throws -> Recording? {
        guard let window = try await chooseWindow() else { return nil }
        let chosenFormat = format()
        let chosenAudio = chosenFormat.supportsAudio ? audio() : .none
        guard let resolvedAudio = await MicrophonePermission.resolveAudio(
            chosenAudio,
            using: resolveMicrophonePermission
        ) else { return nil }
        return try await record(window, audio: resolvedAudio, format: chosenFormat)
    }

    func advance() {
        if isRecording {
            stop()
        }
    }

    func stop() {
        runner.stop()
    }

    private func record(_ window: SCWindow, audio: RecordingAudio, format: RecordingFormat) async throws -> Recording? {
        let windowID = window.windowID
        let windowFrame = ScreenGeometry.flipped(
            window.frame,
            primaryScreenHeight: ScreenGeometry.primaryScreenHeight
        )
        let barAnchor = Self.screen(for: windowFrame).map { (rect: windowFrame, screen: $0) }
        let closeObserver = NSApp.windows
            .first { $0.windowNumber > 0 && $0.windowNumber == Int(windowID) }
            .map { ownWindow in
                NotificationCenter.default.addObserver(
                    forName: NSWindow.willCloseNotification,
                    object: ownWindow,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        Log.capture.info("Recorded window closed")
                        self?.runner.stop()
                    }
                }
            }
        defer {
            if let closeObserver {
                NotificationCenter.default.removeObserver(closeObserver)
            }
        }
        return try await runner.record(
            storage: storage,
            format: format,
            barAnchor: barAnchor,
            shouldEnd: { [windowExists] in
                guard !windowExists(windowID) else { return false }
                Log.capture.info("Recorded window closed")
                return true
            },
            makeRecorder: { url, onStart, onFailure in
                try ScreenRecorder(window: window, url: url, audio: audio, onStart: onStart, onFailure: onFailure)
            }
        )
    }

    static func screen(for rect: CGRect) -> NSScreen? {
        let screens = NSScreen.screens
        let overlapping = screens.compactMap { screen -> (NSScreen, CGFloat)? in
            let overlap = screen.frame.intersection(rect)
            guard !overlap.isNull, !overlap.isEmpty else { return nil }
            return (screen, overlap.width * overlap.height)
        }
        return overlapping.max(by: { $0.1 < $1.1 })?.0 ?? NSScreen.underMouse ?? NSScreen.main ?? screens.first
    }
}
