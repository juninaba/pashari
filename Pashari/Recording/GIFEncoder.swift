import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

/// Metadata read synchronously from a finished GIF file for crash recovery.
nonisolated struct GIFFileInfo: Equatable, Sendable {
    let pixelSize: CGSize
    let duration: TimeInterval

    /// Nil when the file is not a complete GIF.
    init?(contentsOf url: URL) {
        guard let (source, count, size) = Self.openValidatedGIF(at: url) else {
            return nil
        }
        var totalDuration: TimeInterval = 0
        for index in 0..<count {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] else {
                totalDuration += 0.1
                continue
            }
            let unclamped = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
            let clamped = (gif[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue
            let delay = unclamped.flatMap { $0 > 0 ? $0 : nil }
                ?? clamped.flatMap { $0 > 0 ? $0 : nil }
                ?? 0.1
            totalDuration += delay
        }
        pixelSize = size
        duration = totalDuration
    }

    /// Cheap O(1) completeness check (header, trailer, and first frame only)
    /// for scanning interrupted runs without decoding every frame's metadata.
    static func isValidGIF(at url: URL) -> Bool {
        openValidatedGIF(at: url) != nil
    }

    private static func openValidatedGIF(at url: URL) -> (source: CGImageSource, count: Int, size: CGSize)? {
        guard hasGIFHeaderAndTrailer(at: url),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) == UTType.gif.identifier as CFString else {
            return nil
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let firstProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (firstProperties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (firstProperties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else {
            return nil
        }
        return (source, count, CGSize(width: width, height: height))
    }

    private static func hasGIFHeaderAndTrailer(at url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd(), size >= 14 else { return false }
        guard (try? file.seek(toOffset: 0)) != nil,
              let header = try? file.read(upToCount: 6),
              header == Data("GIF89a".utf8) || header == Data("GIF87a".utf8) else {
            return false
        }
        guard (try? file.seek(toOffset: size - 1)) != nil,
              let trailer = try? file.read(upToCount: 1),
              trailer == Data([0x3B]) else {
            return false
        }
        return true
    }
}

/// Converts an MP4 recording (or a trimmed range of it) into a looping animated GIF.
///
/// Preserves the screen's variable frame cadence: static spans become a single
/// frame held for their full duration, while rapid motion is capped at
/// `maxFramesPerSecond` without dropping the settled state after a burst.
nonisolated enum GIFEncoder {
    /// Longest side in pixels. Larger recordings scale down proportionally so
    /// GIFs stay sharp enough for UI text without ballooning in size.
    static let maximumSide = 1280
    static let maxFramesPerSecond: Double = 15
    /// Caps frame count and total rasterized pixels across all frames so long,
    /// high-motion recordings stay bounded in memory and file size (ImageIO
    /// buffers added GIF frames until finalize).
    static let maximumFrameCount = 450
    static let maximumTotalPixels = 150_000_000
    /// Browsers clamp 0–1 cs delays up to 10 cs; 2 cs (0.02 s) is the lowest
    /// universally respected delay.
    static let minimumDelayCentiseconds = 2
    /// GIF stores frame delay as a 16-bit unsigned integer in centiseconds.
    static let maximumDelayCentiseconds = Int(UInt16.max)

    struct PlannedFrame: Equatable, Sendable {
        let sourceTime: CMTime
        let delayCentiseconds: Int
    }

    /// Output dimensions for a video of `pixelSize`, scaled down proportionally
    /// to fit within `maximumSide` without ever upscaling.
    static func outputSize(for pixelSize: CGSize, maximumSide: Int = maximumSide) -> (width: Int, height: Int) {
        let sourceWidth = max(pixelSize.width, 1)
        let sourceHeight = max(pixelSize.height, 1)
        let factor = min(1, CGFloat(maximumSide) / max(sourceWidth, sourceHeight))
        return (
            width: max(1, Int((sourceWidth * factor).rounded())),
            height: max(1, Int((sourceHeight * factor).rounded()))
        )
    }

    /// Chooses which source frames to keep and how long each shows, in whole
    /// centiseconds without cumulative drift.
    static func planFrames(
        timestamps: [CMTime],
        range: CMTimeRange,
        maxFramesPerSecond: Double = maxFramesPerSecond
    ) -> [PlannedFrame] {
        guard range.start.isNumeric, range.duration.isNumeric, range.duration.seconds > 0 else {
            return []
        }
        let sorted = timestamps.filter(\.isNumeric).sorted { $0 < $1 }
        guard !sorted.isEmpty else { return [] }

        var opening: CMTime?
        var inRange: [CMTime] = []
        for time in sorted {
            if time <= range.start {
                opening = time
            } else if time < range.end {
                if inRange.last != time {
                    inRange.append(time)
                }
            } else {
                break
            }
        }

        var events: [(sourceTime: CMTime, offset: CMTime)] = []
        if let opening {
            events.append((sourceTime: opening, offset: .zero))
        }
        for time in inRange {
            events.append((sourceTime: time, offset: time - range.start))
        }
        guard let first = events.first else { return [] }

        let totalDuration = range.duration
        let minInterval = Self.minimumFrameInterval(for: maxFramesPerSecond)
        let doubleInterval = minInterval + minInterval
        let minDelay = CMTime(value: CMTimeValue(minimumDelayCentiseconds), timescale: 100)

        var selected: [(sourceTime: CMTime, offset: CMTime)] = [first]
        var pending: (sourceTime: CMTime, offset: CMTime)?

        for event in events.dropFirst() {
            let lastOffset = selected[selected.count - 1].offset
            let gap = event.offset - lastOffset
            if gap < minInterval {
                pending = event
            } else {
                if let deferred = pending, gap >= doubleInterval {
                    selected.append((sourceTime: deferred.sourceTime, offset: lastOffset + minInterval))
                }
                pending = nil
                selected.append(event)
            }
        }

        let finalLastOffset = selected[selected.count - 1].offset
        if let deferred = pending, totalDuration - finalLastOffset >= minInterval + minDelay {
            selected.append((sourceTime: deferred.sourceTime, offset: finalLastOffset + minInterval))
        }

        let startCs = Int((selected[0].offset.seconds * 100).rounded())
        let endCs = max(startCs + minimumDelayCentiseconds, Int((totalDuration.seconds * 100).rounded()))

        var kept: [(sourceTime: CMTime, cs: Int)] = [(selected[0].sourceTime, startCs)]
        var previousCs = startCs
        for item in selected.dropFirst() {
            let rawCs = Int((item.offset.seconds * 100).rounded())
            let cs = max(previousCs + minimumDelayCentiseconds, rawCs)
            guard cs <= endCs - minimumDelayCentiseconds else { break }
            kept.append((item.sourceTime, cs))
            previousCs = cs
        }

        var planned: [PlannedFrame] = []
        for index in kept.indices {
            let nextCs = index + 1 < kept.count ? kept[index + 1].cs : endCs
            appendSplitFrames(
                sourceTime: kept[index].sourceTime,
                delayCentiseconds: nextCs - kept[index].cs,
                to: &planned
            )
        }
        return planned
    }

    private static func minimumFrameInterval(for maxFramesPerSecond: Double) -> CMTime {
        let clamped = max(maxFramesPerSecond, 100.0 / Double(maximumDelayCentiseconds))
        let rounded = clamped.rounded()
        if rounded >= 1, abs(clamped - rounded) < 1e-9, rounded <= Double(CMTimeScale.max) {
            return CMTime(value: 1, timescale: CMTimeScale(rounded))
        }
        return CMTime(seconds: 1.0 / clamped, preferredTimescale: 60_000)
    }

    /// Plans frames and output size while staying within `maximumFrameCount`
    /// and `maximumTotalPixels` on long, high-motion clips.
    static func budgetedPlanAndSize(
        timestamps: [CMTime],
        range: CMTimeRange,
        pixelSize: CGSize,
        maximumSide: Int = maximumSide,
        maxFramesPerSecond: Double = maxFramesPerSecond,
        maximumFrameCount: Int = maximumFrameCount,
        maximumTotalPixels: Int = maximumTotalPixels
    ) -> (frames: [PlannedFrame], size: (width: Int, height: Int)) {
        var frames = planFrames(
            timestamps: timestamps,
            range: range,
            maxFramesPerSecond: maxFramesPerSecond
        )
        let frameCap = max(1, maximumFrameCount)
        if frames.count > frameCap, range.duration.isNumeric, range.duration.seconds > 0 {
            let budgetFPS = min(maxFramesPerSecond, Double(max(1, frameCap - 1)) / range.duration.seconds)
            frames = planFrames(
                timestamps: timestamps,
                range: range,
                maxFramesPerSecond: budgetFPS
            )
            frames = collapseToFrameCap(frames, cap: frameCap)
        }
        var size = outputSize(for: pixelSize, maximumSide: maximumSide)
        let pixelCap = Double(max(1, maximumTotalPixels))
        let totalPixels = Double(max(frames.count, 1)) * Double(size.width) * Double(size.height)
        if totalPixels > pixelCap {
            let scale = sqrt(pixelCap / totalPixels)
            size = (
                width: max(1, Int((Double(size.width) * scale).rounded(.down))),
                height: max(1, Int((Double(size.height) * scale).rounded(.down)))
            )
        }
        return (frames, size)
    }

    /// Folds trailing frame runs into their predecessor and re-splits delays
    /// over `maximumDelayCentiseconds` so the frame count fits `cap` whenever
    /// the total duration is representable in `cap` GIF frames.
    private static func collapseToFrameCap(_ frames: [PlannedFrame], cap: Int) -> [PlannedFrame] {
        let totalDelay = frames.reduce(0) { $0 + $1.delayCentiseconds }
        let minimumPossible = max(1, (totalDelay + maximumDelayCentiseconds - 1) / maximumDelayCentiseconds)
        let targetCap = max(cap, minimumPossible)
        guard frames.count > targetCap else { return frames }

        var runs: [(sourceTime: CMTime, delayCentiseconds: Int)] = []
        for frame in frames {
            if let last = runs.last, last.sourceTime == frame.sourceTime {
                runs[runs.count - 1].delayCentiseconds += frame.delayCentiseconds
            } else {
                runs.append((frame.sourceTime, frame.delayCentiseconds))
            }
        }

        func chunkCount(for delay: Int) -> Int {
            max(1, (delay + maximumDelayCentiseconds - 1) / maximumDelayCentiseconds)
        }

        var totalFrames = runs.reduce(0) { $0 + chunkCount(for: $1.delayCentiseconds) }
        while totalFrames > targetCap, runs.count > 1 {
            let tail = runs.removeLast()
            let prevIndex = runs.count - 1
            totalFrames -= chunkCount(for: tail.delayCentiseconds)
            totalFrames -= chunkCount(for: runs[prevIndex].delayCentiseconds)
            runs[prevIndex].delayCentiseconds += tail.delayCentiseconds
            totalFrames += chunkCount(for: runs[prevIndex].delayCentiseconds)
        }

        var result: [PlannedFrame] = []
        for run in runs {
            appendSplitFrames(
                sourceTime: run.sourceTime,
                delayCentiseconds: run.delayCentiseconds,
                to: &result
            )
        }
        return result
    }

    private static func appendSplitFrames(
        sourceTime: CMTime,
        delayCentiseconds: Int,
        to output: inout [PlannedFrame]
    ) {
        var remaining = max(minimumDelayCentiseconds, delayCentiseconds)
        while remaining > maximumDelayCentiseconds {
            // Keep the final chunk >= minimumDelayCentiseconds without inflating total duration.
            let chunk = min(maximumDelayCentiseconds, remaining - minimumDelayCentiseconds)
            output.append(PlannedFrame(sourceTime: sourceTime, delayCentiseconds: chunk))
            remaining -= chunk
        }
        output.append(PlannedFrame(sourceTime: sourceTime, delayCentiseconds: remaining))
    }

    @concurrent
    static func encode(
        from url: URL,
        range: CMTimeRange? = nil,
        to destination: URL,
        maximumSide: Int = maximumSide,
        maxFramesPerSecond: Double = maxFramesPerSecond
    ) async throws {
        do {
            try Task.checkCancellation()
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw CaptureError.cannotEncodeGIF
            }
            let naturalSize = try await track.load(.naturalSize)
            guard naturalSize.width > 0, naturalSize.height > 0 else {
                throw CaptureError.cannotEncodeGIF
            }
            let assetDuration = try await asset.load(.duration)
            guard assetDuration.isNumeric, assetDuration.seconds > 0 else {
                throw CaptureError.cannotEncodeGIF
            }
            let exportRange: CMTimeRange
            if let range {
                guard range.start.isNumeric, range.duration.isNumeric, range.start < assetDuration else {
                    throw CaptureError.cannotEncodeGIF
                }
                let clampedStart = max(.zero, range.start)
                let clampedEnd = min(range.end, assetDuration)
                exportRange = CMTimeRange(start: clampedStart, end: clampedEnd)
            } else {
                exportRange = CMTimeRange(start: .zero, duration: assetDuration)
            }
            guard exportRange.duration.isNumeric, exportRange.duration.seconds > 0 else {
                throw CaptureError.cannotEncodeGIF
            }

            let timestamps = try readSampleTimestamps(asset: asset, track: track, range: exportRange)
            try Task.checkCancellation()
            let (schedule, targetSize) = budgetedPlanAndSize(
                timestamps: timestamps,
                range: exportRange,
                pixelSize: naturalSize,
                maximumSide: maximumSide,
                maxFramesPerSecond: maxFramesPerSecond
            )
            guard !schedule.isEmpty else {
                throw CaptureError.cannotEncodeGIF
            }

            guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: nil,
                      width: targetSize.width,
                      height: targetSize.height,
                      bitsPerComponent: 8,
                      bytesPerRow: 0,
                      space: sRGB,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  ) else {
                throw CaptureError.cannotEncodeGIF
            }
            context.interpolationQuality = .high
            let drawRect = CGRect(x: 0, y: 0, width: targetSize.width, height: targetSize.height)

            guard let gifDestination = CGImageDestinationCreateWithURL(
                destination as CFURL,
                UTType.gif.identifier as CFString,
                schedule.count,
                nil
            ) else {
                throw CaptureError.cannotEncodeGIF
            }
            let fileProperties: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFLoopCount: 0,
                ],
            ]
            CGImageDestinationSetProperties(gifDestination, fileProperties as CFDictionary)

            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = exportRange
            let videoOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ])
            videoOutput.alwaysCopiesSampleData = false
            reader.add(videoOutput)
            guard reader.startReading() else {
                throw reader.error ?? CaptureError.cannotEncodeGIF
            }
            defer {
                if reader.status == .reading {
                    reader.cancelReading()
                }
            }

            func nextDecodedFrame() throws -> (buffer: CVPixelBuffer, pts: CMTime)? {
                while let sample = videoOutput.copyNextSampleBuffer() {
                    guard let buffer = sample.imageBuffer else { continue }
                    return (buffer, sample.presentationTimeStamp)
                }
                if reader.status == .failed {
                    throw reader.error ?? CaptureError.cannotEncodeGIF
                }
                return nil
            }

            var current = try nextDecodedFrame()
            var upcoming = try nextDecodedFrame()
            guard current != nil else {
                throw CaptureError.cannotEncodeGIF
            }

            var cachedFrame: (pts: CMTime, image: CGImage)?

            for planned in schedule {
                try Task.checkCancellation()
                while let next = upcoming, next.pts <= planned.sourceTime {
                    current = next
                    upcoming = try nextDecodedFrame()
                }
                guard let active = current else {
                    throw CaptureError.cannotEncodeGIF
                }
                try autoreleasepool {
                    let frameImage: CGImage
                    if let cached = cachedFrame, cached.pts == active.pts {
                        frameImage = cached.image
                    } else {
                        var rawImage: CGImage?
                        let status = VTCreateCGImageFromCVPixelBuffer(active.buffer, options: nil, imageOut: &rawImage)
                        guard status == noErr, let rawImage else {
                            throw CaptureError.cannotEncodeGIF
                        }
                        context.draw(rawImage, in: drawRect)
                        guard let rendered = context.makeImage() else {
                            throw CaptureError.cannotEncodeGIF
                        }
                        cachedFrame = (active.pts, rendered)
                        frameImage = rendered
                    }
                    let delay = Double(planned.delayCentiseconds) / 100.0
                    let frameProperties: [CFString: Any] = [
                        kCGImagePropertyGIFDictionary: [
                            kCGImagePropertyGIFUnclampedDelayTime: delay,
                            kCGImagePropertyGIFDelayTime: delay,
                        ],
                    ]
                    CGImageDestinationAddImage(gifDestination, frameImage, frameProperties as CFDictionary)
                }
            }

            if reader.status == .failed {
                throw reader.error ?? CaptureError.cannotEncodeGIF
            }
            try Task.checkCancellation()

            guard CGImageDestinationFinalize(gifDestination) else {
                throw CaptureError.cannotEncodeGIF
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            if error is CancellationError || error is CaptureError {
                throw error
            }
            throw CaptureError.cannotEncodeGIF
        }
    }

    private static func readSampleTimestamps(
        asset: AVURLAsset,
        track: AVAssetTrack,
        range: CMTimeRange
    ) throws -> [CMTime] {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? CaptureError.cannotEncodeGIF
        }
        defer {
            if reader.status == .reading {
                reader.cancelReading()
            }
        }
        var timestamps: [CMTime] = []
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            timestamps.append(sample.presentationTimeStamp)
        }
        guard reader.status == .completed else {
            throw reader.error ?? CaptureError.cannotEncodeGIF
        }
        return timestamps
    }
}
