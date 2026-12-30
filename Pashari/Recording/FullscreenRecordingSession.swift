import AppKit

final class FullscreenRecordingSession: RecordingSession {
    var onRecordingChange: ((Bool) -> Void)? {
        get { runner.onRecordingChange }
        set { runner.onRecordingChange = newValue }
    }

    var isRecording: Bool { runner.isRecording }
    var canAdvance: Bool { runner.canStop }

    private let storage: CaptureStorage
    private let format: @MainActor () -> RecordingFormat
    private let audio: @MainActor () -> RecordingAudio
    private let resolveMicrophonePermission: @MainActor () async -> MicrophonePermission.RecordingDecision
    private let runner = RecordingRunner()

    init(
        storage: CaptureStorage,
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
        self.format = format
        self.audio = audio
        self.resolveMicrophonePermission = resolveMicrophonePermission
    }

    func run() async throws -> Recording? {
        guard let screen = NSScreen.underMouse ?? NSScreen.main else {
            throw CaptureError.displayNotFound
        }
        let chosenFormat = format()
        let chosenAudio = chosenFormat.supportsAudio ? audio() : .none
        guard let resolvedAudio = await MicrophonePermission.resolveAudio(
            chosenAudio,
            using: resolveMicrophonePermission
        ) else { return nil }
        return try await runner.record(
            storage: storage,
            format: chosenFormat,
            barAnchor: (rect: screen.visibleFrame, screen: screen),
            makeRecorder: { [runner] url, onStart, onFailure in
                let filter = try await ScreenCapturer.recordingFilter(for: screen)
                guard !runner.hasEnded else { return nil }
                return try ScreenRecorder(
                    filter: filter,
                    url: url,
                    audio: resolvedAudio,
                    onStart: onStart,
                    onFailure: onFailure
                )
            }
        )
    }

    func advance() {
        stop()
    }

    func stop() {
        runner.stop()
    }
}
