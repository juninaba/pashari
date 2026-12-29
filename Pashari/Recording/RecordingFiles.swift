import AVFoundation
import Foundation

enum RecordingFiles {
    nonisolated static func gifURL(for mp4URL: URL) -> URL {
        mp4URL.deletingPathExtension().appendingPathExtension(RecordingFormat.gif.pathExtension)
    }

    @concurrent
    static func move(_ url: URL, into directory: URL, named name: String? = nil) async throws -> URL {
        let destination = ScreenshotWriter.availableURL(in: directory, named: name ?? url.lastPathComponent)
        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            throw CaptureError.cannotSaveRecording(destination)
        }
        return destination
    }

    nonisolated private static func trimTempURL(beside url: URL) -> URL {
        url.deletingLastPathComponent().appending(path: "trimming-\(UUID().uuidString).mp4")
    }

    /// Whether a trim made the file with this name: the cut itself, or the
    /// media AVFoundation keeps next to it until the cut is whole, as in
    /// "trimming-<UUID>.mp4.sb-0b220e3e-St5Ded".
    nonisolated static func isTrimTempFile(named name: String) -> Bool {
        name.wholeMatch(
            of: /trimming-[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}\.mp4(\.sb-[0-9A-Za-z-]+)?/
        ) != nil
    }

    @concurrent
    static func trim(_ url: URL, to range: CMTimeRange) async throws {
        let trimmed = trimTempURL(beside: url)
        do {
            try await export(url, range, to: trimmed)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: trimmed)
        } catch {
            try? FileManager.default.removeItem(at: trimmed)
            throw CaptureError.cannotTrimRecording
        }
    }

    @concurrent
    static func trim(_ url: URL, to range: CMTimeRange, into directory: URL) async throws {
        let cut = trimTempURL(beside: url)
        do {
            try await export(url, range, to: cut)
            _ = try await move(cut, into: directory, named: url.lastPathComponent)
        } catch {
            try? FileManager.default.removeItem(at: cut)
            throw error
        }
    }

    nonisolated static func publishTemporaryGIF(_ temp: URL, to destination: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: temp)
        } else {
            try manager.moveItem(at: temp, to: destination)
        }
    }

    @concurrent
    static func exportGIF(_ url: URL, range: CMTimeRange? = nil, to destination: URL) async throws {
        let temp = destination.deletingLastPathComponent().appending(path: "encoding-\(UUID().uuidString).gif")
        do {
            try await GIFEncoder.encode(from: url, range: range, to: temp)
            try Task.checkCancellation()
            try publishTemporaryGIF(temp, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            if error is CancellationError || error is CaptureError {
                throw error
            }
            throw CaptureError.cannotEncodeGIF
        }
    }

    @concurrent
    static func exportGIF(_ url: URL, range: CMTimeRange? = nil, into directory: URL) async throws -> URL {
        let temp = url.deletingLastPathComponent().appending(path: "encoding-\(UUID().uuidString).gif")
        do {
            try await GIFEncoder.encode(from: url, range: range, to: temp)
            try Task.checkCancellation()
            return try await move(temp, into: directory, named: gifURL(for: url).lastPathComponent)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    @concurrent
    private static func export(_ url: URL, _ range: CMTimeRange, to destination: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.cannotTrimRecording
        }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        let size = try await track.load(.naturalSize)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let videoOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        videoOutput.alwaysCopiesSampleData = false
        reader.add(videoOutput)

        let audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack {
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: RecordingWriter.audioSampleRate,
                AVNumberOfChannelsKey: RecordingWriter.audioChannelCount,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            output.alwaysCopiesSampleData = false
            reader.add(output)
            audioOutput = output
        } else {
            audioOutput = nil
        }

        guard reader.startReading() else { throw reader.error ?? CaptureError.cannotTrimRecording }

        func nextVideoFrame() -> (frame: CVPixelBuffer, time: CMTime)? {
            while let sample = videoOutput.copyNextSampleBuffer() {
                guard let frame = sample.imageBuffer else { continue }
                return (frame, sample.presentationTimeStamp - range.start)
            }
            return nil
        }

        func nextAudioBuffer() -> (buffer: CMSampleBuffer, time: CMTime)? {
            guard let audioOutput else { return nil }
            while let sample = audioOutput.copyNextSampleBuffer() {
                guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                return (sample, sample.presentationTimeStamp - range.start)
            }
            return nil
        }

        var opening: CVPixelBuffer?
        var pendingVideo: (frame: CVPixelBuffer, time: CMTime)?
        while let candidate = nextVideoFrame() {
            if candidate.time <= .zero {
                opening = candidate.frame
            } else {
                pendingVideo = candidate
                break
            }
        }
        let firstVideo: (frame: CVPixelBuffer, time: CMTime)
        if let frame = opening {
            firstVideo = (frame, .zero)
        } else if let first = pendingVideo {
            firstVideo = first
            pendingVideo = nextVideoFrame()
        } else {
            reader.cancelReading()
            throw CaptureError.cannotTrimRecording
        }

        let writer = try RecordingWriter(
            url: destination,
            width: Int(size.width),
            height: Int(size.height),
            audioSources: audioOutput == nil ? [] : [.system],
            maximumDuration: max(.zero, range.duration - firstVideo.time),
            isRealTime: false
        )
        do {
            try append(firstVideo.frame, at: firstVideo.time, to: writer)

            var videoFinished = false
            var pendingAudio = nextAudioBuffer()
            var audioFinished = audioOutput == nil
            if !audioFinished, pendingAudio == nil {
                try writer.finishAudio(at: range.duration)
                audioFinished = true
            }

            func stepVideo() throws {
                if let video = pendingVideo {
                    try append(video.frame, at: video.time, to: writer)
                    pendingVideo = nextVideoFrame()
                } else {
                    try writer.finishVideo(at: range.duration)
                    videoFinished = true
                }
            }

            func stepAudio() throws {
                if writer.hasPendingAudio {
                    try writer.drainAudio(upTo: range.duration)
                } else if let audio = pendingAudio {
                    try writer.appendAudio(audio.buffer, from: .system, at: audio.time, upTo: range.duration)
                    pendingAudio = nextAudioBuffer()
                }
                if pendingAudio == nil, !writer.hasPendingAudio {
                    try writer.finishAudio(at: range.duration)
                    audioFinished = true
                }
            }

            var stalledChecks = 0
            while !videoFinished || !audioFinished {
                let canWriteVideo = !videoFinished && writer.isReadyForMoreVideo
                let canWriteAudio = !audioFinished && writer.isReadyForMoreAudio
                if canWriteVideo && canWriteAudio {
                    let videoTime = pendingVideo?.time ?? range.duration
                    let audioTime = pendingAudio?.time ?? range.duration
                    if !writer.hasPendingAudio, videoTime <= audioTime {
                        try stepVideo()
                    } else {
                        try stepAudio()
                    }
                    stalledChecks = 0
                } else if canWriteVideo {
                    try stepVideo()
                    stalledChecks = 0
                } else if canWriteAudio {
                    try stepAudio()
                    stalledChecks = 0
                } else {
                    guard writer.isWriting, stalledChecks < 2_000 else {
                        throw CaptureError.cannotTrimRecording
                    }
                    stalledChecks += 1
                    usleep(5_000)
                }
            }
            guard reader.status == .completed else { throw reader.error ?? CaptureError.cannotTrimRecording }
        } catch {
            reader.cancelReading()
            writer.cancel()
            throw error
        }
        let duration = try await withCheckedThrowingContinuation { continuation in
            writer.finish(at: range.duration) { continuation.resume(with: $0) }
        }
        guard duration != nil else { throw CaptureError.cannotTrimRecording }
    }

    nonisolated private static func append(_ frame: CVPixelBuffer, at time: CMTime, to writer: RecordingWriter) throws {
        guard try writer.append(frame, at: time) == .appended else { throw CaptureError.cannotTrimRecording }
    }
}
