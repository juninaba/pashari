import AVFoundation
import CoreMedia
import ScreenCaptureKit

nonisolated final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let maximumSide = 4096

    let url: URL
    let pointSize: CGSize
    let width: Int
    let height: Int
    private(set) var audio: RecordingAudio

    private let queue = DispatchQueue(label: "io.github.juninaba.pashari.screen-recorder", qos: .userInteractive)
    private let filter: SCContentFilter
    private let configuration: SCStreamConfiguration
    private let microphoneDevice: AVCaptureDevice?
    private var stream: SCStream?
    private var microphoneCapture: MicrophoneCapture?
    private let onStart: @Sendable () -> Void
    private let onFailure: @Sendable (Error) -> Void

    // On `queue`.
    private let writer: RecordingWriter
    private var activeStreamID: ObjectIdentifier?
    private var hasStarted = false
    private var hasFailed = false
    private var endTime: CMTime?

    convenience init(
        area: CGRect? = nil,
        filter: SCContentFilter,
        url: URL,
        audio: RecordingAudio = .none,
        onStart: @escaping @Sendable () -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) throws {
        let (effectiveAudio, microphoneDevice) = Self.resolveAudioDevice(for: audio)
        let scale = CGFloat(filter.pointPixelScale)
        let pointSize = area?.size ?? filter.contentRect.size
        let size = Self.pixelSize(of: pointSize, scale: scale)
        let configuration = Self.makeConfiguration(width: size.width, height: size.height, audio: effectiveAudio)
        if let area {
            configuration.sourceRect = Self.sourceRect(
                of: area,
                width: size.width,
                height: size.height,
                scale: scale
            )
        }
        try self.init(
            filter: filter,
            configuration: configuration,
            pointSize: pointSize,
            width: size.width,
            height: size.height,
            url: url,
            audio: effectiveAudio,
            microphoneDevice: microphoneDevice,
            onStart: onStart,
            onFailure: onFailure
        )
    }

    convenience init(
        window: SCWindow,
        url: URL,
        audio: RecordingAudio = .none,
        onStart: @escaping @Sendable () -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) throws {
        let (effectiveAudio, microphoneDevice) = Self.resolveAudioDevice(for: audio)
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let contentSize = filter.contentRect.size
        let scale = CGFloat(filter.pointPixelScale)
        guard contentSize.width > 0, contentSize.height > 0, scale > 0 else {
            throw CaptureError.windowNotFound
        }
        let size = Self.pixelSize(of: contentSize, scale: scale)
        let configuration = Self.makeConfiguration(width: size.width, height: size.height, audio: effectiveAudio)
        configuration.ignoreShadowsSingleWindow = true
        configuration.ignoreGlobalClipSingleWindow = true
        configuration.scalesToFit = true
        configuration.preservesAspectRatio = true
        try self.init(
            filter: filter,
            configuration: configuration,
            pointSize: contentSize,
            width: size.width,
            height: size.height,
            url: url,
            audio: effectiveAudio,
            microphoneDevice: microphoneDevice,
            onStart: onStart,
            onFailure: onFailure
        )
    }

    private init(
        filter: SCContentFilter,
        configuration: SCStreamConfiguration,
        pointSize: CGSize,
        width: Int,
        height: Int,
        url: URL,
        audio: RecordingAudio,
        microphoneDevice: AVCaptureDevice?,
        onStart: @escaping @Sendable () -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) throws {
        self.url = url
        self.pointSize = pointSize
        self.width = width
        self.height = height
        self.audio = audio
        self.filter = filter
        self.configuration = configuration
        self.microphoneDevice = microphoneDevice
        writer = try RecordingWriter(url: url, width: width, height: height, audioSources: audio.sources)
        self.onStart = onStart
        self.onFailure = onFailure
        super.init()
        stream = SCStream(filter: filter, configuration: configuration, delegate: self)
    }

    private static func resolveAudioDevice(for audio: RecordingAudio) -> (RecordingAudio, AVCaptureDevice?) {
        guard audio.microphone else { return (audio, nil) }
        guard let device = AVCaptureDevice.default(for: .audio) else {
            Log.capture.info("No microphone available; recording without microphone")
            return (RecordingAudio(systemAudio: audio.systemAudio, microphone: false), nil)
        }
        return (audio, device)
    }

    static func makeConfiguration(
        width: Int,
        height: Int,
        audio: RecordingAudio
    ) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.captureResolution = .best
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.showsCursor = true
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.queueDepth = 6
        if audio.systemAudio {
            configuration.capturesAudio = true
            configuration.sampleRate = RecordingWriter.audioSampleRate
            configuration.channelCount = RecordingWriter.audioChannelCount
            configuration.excludesCurrentProcessAudio = true
        }
        if audio.microphone {
            if #available(macOS 15.0, *) {
                configuration.captureMicrophone = true
            }
        }
        return configuration
    }

    static func pixelSize(of size: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        let width = size.width * scale
        let height = size.height * scale
        let factor = min(1, CGFloat(maximumSide) / max(width, height, 1))
        func even(_ length: CGFloat) -> Int {
            max(2, Int((length * factor + 0.001) / 2) * 2)
        }
        return (even(width), even(height))
    }

    static func sourceRect(of area: CGRect, width: Int, height: Int, scale: CGFloat) -> CGRect {
        let shown = CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        let pixel = 1 / scale + 0.001
        guard shown.width <= area.width, shown.height <= area.height,
              area.width - shown.width <= pixel, area.height - shown.height <= pixel
        else { return area }
        return CGRect(origin: area.origin, size: shown)
    }

    nonisolated static func bytesWritten(to url: URL) -> Int {
        let folder = url.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix(url.lastPathComponent) }
            .compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }
            .reduce(0, +)
    }

    func start() async throws {
        guard let stream else { return }
        let streamID = ObjectIdentifier(stream)
        queue.sync { self.activeStreamID = streamID }
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            if audio.systemAudio {
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            }
            if audio.microphone {
                if #available(macOS 15.0, *) {
                    do {
                        try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
                    } catch {
                        Log.capture.warning(
                            "Microphone output could not be added; continuing without microphone: \(error.localizedDescription, privacy: .public)"
                        )
                        try await restartStreamWithoutMicrophone()
                        return
                    }
                } else {
                    await startFallbackMicrophoneCapture(for: stream)
                }
            }
            do {
                try await stream.startCapture()
            } catch {
                if #available(macOS 15.0, *), audio.microphone, Self.isMicrophoneStartError(error) {
                    Log.capture.warning(
                        "Microphone capture failed to start; continuing without microphone: \(error.localizedDescription, privacy: .public)"
                    )
                    try await restartStreamWithoutMicrophone()
                } else {
                    throw error
                }
            }
        } catch {
            await microphoneCapture?.stop()
            microphoneCapture = nil
            self.stream = nil
            queue.async {
                self.activeStreamID = nil
                self.writer.cancel()
            }
            throw error
        }
    }

    private func startFallbackMicrophoneCapture(for stream: SCStream) async {
        guard let device = microphoneDevice else { return }
        do {
            let capture = try MicrophoneCapture(
                device: device,
                sampleQueue: queue,
                targetClock: stream.synchronizationClock ?? CMClockGetHostTimeClock(),
                onSample: { [weak self] sampleBuffer, time in
                    self?.handleAudio(sampleBuffer, from: .microphone, at: time)
                }
            )
            try await capture.start()
            microphoneCapture = capture
        } catch {
            Log.capture.warning(
                "Microphone capture failed to start; continuing without microphone: \(error.localizedDescription, privacy: .public)"
            )
            audio.microphone = false
            queue.sync { self.writer.disableAudioSource(.microphone) }
        }
    }

    @available(macOS 15.0, *)
    private func restartStreamWithoutMicrophone() async throws {
        configuration.captureMicrophone = false
        audio.microphone = false
        let retryStream = SCStream(filter: filter, configuration: configuration, delegate: self)
        let retryStreamID = ObjectIdentifier(retryStream)
        self.stream = retryStream
        queue.sync {
            self.activeStreamID = retryStreamID
            self.writer.disableAudioSource(.microphone)
        }
        try retryStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if audio.systemAudio {
            try retryStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        }
        try await retryStream.startCapture()
    }

    @available(macOS 15.0, *)
    static func isMicrophoneStartError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == SCStreamErrorDomain
            && nsError.code == SCStreamError.Code.failedToStartMicrophoneCapture.rawValue
    }

    func end() {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        queue.async {
            if self.endTime == nil { self.endTime = now }
        }
    }

    func stop() async throws -> TimeInterval? {
        end()
        try? await stream?.stopCapture()
        stream = nil
        await microphoneCapture?.stop()
        microphoneCapture = nil
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.activeStreamID = nil
                let end = self.endTime ?? CMClockGetTime(CMClockGetHostTimeClock())
                self.writer.finish(at: end) { continuation.resume(with: $0) }
            }
        }
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard ObjectIdentifier(stream) == activeStreamID else { return }
        if type == .screen {
            handleVideo(sampleBuffer)
        } else if type == .audio {
            handleAudio(sampleBuffer, from: .system)
        } else if #available(macOS 15.0, *), type == .microphone {
            handleAudio(sampleBuffer, from: .microphone)
        }
    }

    private func handleVideo(_ sampleBuffer: CMSampleBuffer) {
        guard
            !hasFailed,
            sampleBuffer.hasNewScreenFrame,
            let pixelBuffer = sampleBuffer.imageBuffer,
            CVPixelBufferGetWidth(pixelBuffer) == width,
            CVPixelBufferGetHeight(pixelBuffer) == height
        else { return }

        if let endTime, sampleBuffer.presentationTimeStamp > endTime { return }
        do {
            let outcome = try writer.append(pixelBuffer, at: sampleBuffer.presentationTimeStamp)
            if outcome == .appended, !hasStarted {
                hasStarted = true
                onStart()
            }
        } catch {
            hasFailed = true
            Log.capture.error("Recording could not be written: \(error.localizedDescription, privacy: .public)")
            onFailure(error)
        }
    }

    private func handleAudio(
        _ sampleBuffer: CMSampleBuffer,
        from source: AudioMixer.Source,
        at time: CMTime? = nil
    ) {
        guard !hasFailed else { return }
        let pts = time ?? sampleBuffer.presentationTimeStamp
        if let endTime, pts >= endTime { return }
        do {
            try writer.appendAudio(sampleBuffer, from: source, at: pts, upTo: endTime)
        } catch {
            hasFailed = true
            Log.capture.error("Recording audio could not be written: \(error.localizedDescription, privacy: .public)")
            onFailure(error)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let streamID = ObjectIdentifier(stream)
        queue.async {
            guard streamID == self.activeStreamID, !self.hasFailed else { return }
            self.hasFailed = true
            Log.capture.error("Recording stopped: \(error.localizedDescription, privacy: .public)")
            self.onFailure(error)
        }
    }
}
