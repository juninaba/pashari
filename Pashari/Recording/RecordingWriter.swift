import AVFoundation
import CoreVideo

// Callers must serialize access to each writer.
nonisolated final class RecordingWriter: @unchecked Sendable {
    enum Outcome: Equatable {
        case appended
        case dropped
        case full
    }

    static let maximumDuration = CMTime(value: 300, timescale: 1)
    static let audioSampleRate = AudioMixer.sampleRate
    static let audioChannelCount = AudioMixer.channelCount

    let url: URL
    private let maximumDuration: CMTime
    private let isRealTime: Bool
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audioInput: AVAssetWriterInput?
    private let audioMixer: AudioMixer?
    private var startTime: CMTime?
    private var lastFrame: (buffer: CVPixelBuffer, time: CMTime)?
    private var isVideoFinished = false
    private var isAudioFinished = false
    private var finalEndTime: CMTime?

    var isReadyForMoreVideo: Bool { !isVideoFinished && input.isReadyForMoreMediaData }
    var isReadyForMoreAudio: Bool { !isAudioFinished && (audioInput?.isReadyForMoreMediaData ?? false) }
    var hasPendingAudio: Bool { !isAudioFinished && (audioMixer?.hasPendingAudio == true) }
    var isWriting: Bool { writer.status == .writing }

    init(
        url: URL,
        width: Int,
        height: Int,
        audioSources: Set<AudioMixer.Source> = [],
        maximumDuration: CMTime = RecordingWriter.maximumDuration,
        isRealTime: Bool = true
    ) throws {
        self.url = url
        self.maximumDuration = maximumDuration
        self.isRealTime = isRealTime
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: Self.outputSettings(width: width, height: height)
        )
        input.expectsMediaDataInRealTime = isRealTime
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)

        if audioSources.isEmpty {
            audioInput = nil
            audioMixer = nil
        } else {
            let audio = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: Self.audioOutputSettings()
            )
            audio.expectsMediaDataInRealTime = isRealTime
            guard writer.canAdd(audio) else { throw CocoaError(.fileWriteUnknown) }
            writer.add(audio)
            audioInput = audio
            audioMixer = try AudioMixer(
                sources: audioSources,
                maximumDuration: maximumDuration,
                maximumBufferedFrames: isRealTime ? AudioMixer.defaultMaximumBufferedFrames : nil
            )
        }
    }

    func append(_ buffer: CVPixelBuffer, at time: CMTime) throws -> Outcome {
        let start: CMTime
        if let startTime {
            start = startTime
        } else {
            guard writer.startWriting() else { throw failure }
            writer.startSession(atSourceTime: time)
            startTime = time
            start = time
        }
        guard time - start < maximumDuration else { return .full }
        if let lastFrame, time <= lastFrame.time { return .dropped }
        guard input.isReadyForMoreMediaData || (!isRealTime && waitUntilReady(input, seconds: 10)) else { return .dropped }
        guard adaptor.append(buffer, withPresentationTime: time) else { throw failure }
        lastFrame = (buffer, time)
        return .appended
    }

    func disableAudioSource(_ source: AudioMixer.Source) {
        audioMixer?.removeSource(source)
    }

    func appendAudio(
        _ sampleBuffer: CMSampleBuffer,
        from source: AudioMixer.Source,
        at presentationTime: CMTime? = nil,
        upTo endTime: CMTime? = nil
    ) throws {
        guard let audioInput, let audioMixer, let startTime, !isAudioFinished, writer.status == .writing else { return }
        let time = presentationTime ?? sampleBuffer.presentationTimeStamp
        try audioMixer.append(sampleBuffer, from: source, at: time, startTime: startTime, upTo: endTime) { chunk in
            try writeAudioChunk(chunk, to: audioInput, waitSeconds: 0)
        }
    }

    func drainAudio(upTo endTime: CMTime) throws {
        guard let audioInput, let audioMixer, let startTime, !isAudioFinished, writer.status == .writing else { return }
        try audioMixer.drainReady(startTime: startTime, upTo: endTime) { chunk in
            try writeAudioChunk(chunk, to: audioInput, waitSeconds: 0)
        }
    }

    func finishVideo(at time: CMTime) throws {
        guard !isVideoFinished, let startTime, let lastFrame else { return }
        let end = max(min(time, startTime + maximumDuration), lastFrame.time)
        if end > lastFrame.time {
            let ended = waitUntilReady(input, seconds: isRealTime ? 1 : 10)
                && adaptor.append(lastFrame.buffer, withPresentationTime: end)
            if !ended, !isRealTime {
                throw failure
            }
        }
        self.lastFrame = nil
        finalEndTime = end
        isVideoFinished = true
        input.markAsFinished()
    }

    func finishAudio(at time: CMTime) throws {
        guard !isAudioFinished, let audioInput, let audioMixer, let startTime else { return }
        let end = min(time, startTime + maximumDuration)
        defer {
            isAudioFinished = true
            audioInput.markAsFinished()
        }
        try audioMixer.flush(upTo: end, startTime: startTime) { chunk in
            try writeAudioChunk(chunk, to: audioInput, waitSeconds: isRealTime ? 1 : 10)
        }
    }

    func finish(at time: CMTime, completion: @escaping @Sendable (Result<TimeInterval?, Error>) -> Void) {
        guard let startTime, lastFrame != nil || isVideoFinished else {
            cancel()
            completion(.success(nil))
            return
        }
        do {
            try finishVideo(at: time)
        } catch {
            cancel()
            completion(.failure(error))
            return
        }
        let end = finalEndTime ?? min(time, startTime + maximumDuration)
        if audioInput != nil {
            do {
                try finishAudio(at: end)
            } catch {
                if !isRealTime {
                    cancel()
                    completion(.failure(error))
                    return
                }
                Log.capture.error("Recording audio could not be flushed: \(error.localizedDescription, privacy: .public)")
            }
        }
        writer.endSession(atSourceTime: end)
        writer.finishWriting { [self] in
            guard writer.status == .completed else {
                let error = failure
                try? FileManager.default.removeItem(at: url)
                completion(.failure(error))
                return
            }
            completion(.success((end - startTime).seconds))
        }
    }

    func cancel() {
        if writer.status == .writing {
            writer.cancelWriting()
        }
        audioMixer?.reset()
        lastFrame = nil
        isVideoFinished = false
        isAudioFinished = false
        finalEndTime = nil
        try? FileManager.default.removeItem(at: url)
    }

    private var failure: Error {
        writer.error ?? CocoaError(.fileWriteUnknown)
    }

    private func writeAudioChunk(
        _ sampleBuffer: CMSampleBuffer,
        to audioInput: AVAssetWriterInput,
        waitSeconds: Int
    ) throws -> Bool {
        if waitSeconds == 0 {
            guard audioInput.isReadyForMoreMediaData else { return false }
        } else {
            guard waitUntilReady(audioInput, seconds: waitSeconds) else {
                if !isRealTime { throw failure }
                return false
            }
        }
        guard audioInput.append(sampleBuffer) else { throw failure }
        return true
    }

    private func waitUntilReady(_ writerInput: AVAssetWriterInput, seconds: Int) -> Bool {
        for _ in 0..<(seconds * 200) {
            if writerInput.isReadyForMoreMediaData { return true }
            guard writer.status == .writing else { return false }
            usleep(5_000)
        }
        return false
    }

    private static func audioOutputSettings() -> [String: Any] {
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let layoutData = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: audioSampleRate,
            AVNumberOfChannelsKey: audioChannelCount,
            AVChannelLayoutKey: layoutData,
            AVEncoderBitRateKey: 128_000,
        ]
    }

    private static func outputSettings(width: Int, height: Int) -> [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoQualityKey: 0.75,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoExpectedSourceFrameRateKey: 60,
            ],
        ]
    }
}
