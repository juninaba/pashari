import AVFoundation
import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// As soon as it is created it starts encoding the PNG in the background and
/// writes it to a working file. Once that succeeds, only metadata stays in
/// memory. Copy, Save and the editor read the file when they need it.
///
/// A recording comes with its MP4 already written.
final class PendingCapture {
    // Keep the pin style across recovery without changing the exported PNG.
    private nonisolated static let cutoutAttribute = "io.github.juninaba.pashari.cutout"

    struct File: Sendable {
        let data: Data
        let url: URL
    }

    enum Kind: Equatable {
        case screenshot
        case recording(duration: TimeInterval, format: RecordingFormat)
    }

    let kind: Kind
    let pointSize: CGSize
    let capturedAt: Date
    var screenFrame: CGRect?
    private(set) var isCutout = false
    private let scale: CGFloat
    private var original: Screenshot?
    private var sourceRecording: Recording?
    private var folderURL: URL?
    private var isPreparingCancelled = false

    private enum Backing {
        case preparing(Task<URL, Error>)
        case ready(URL)
        case failed
    }
    private var backing: Backing

    /// The file, once it is ready. Drag and drop needs the answer right away
    /// and cannot wait, so it reads this instead of awaiting `fileURL()`.
    var readyFileURL: URL? {
        guard case .ready(let url) = backing else { return nil }
        return url
    }

    var isPreparingGIF: Bool {
        guard recordingFormat == .gif, case .preparing = backing else { return false }
        return true
    }

    init(screenshot: Screenshot, storage: CaptureStorage) {
        kind = .screenshot
        pointSize = screenshot.pointSize
        capturedAt = screenshot.capturedAt
        screenFrame = screenshot.screenFrame
        isCutout = screenshot.isCutout
        scale = screenshot.scale
        original = screenshot
        // Each capture gets a folder of its own, so the file inside can
        // carry the plain name it will have wherever it is dropped.
        backing = .preparing(Task {
            let data = try await ScreenshotWriter.pngData(for: screenshot)
            let url = try storage.makeCaptureDirectory()
                .appending(path: ScreenshotWriter.fileName(capturedAt: screenshot.capturedAt))
            try await Self.write(data, to: url, isCutout: screenshot.isCutout)
            return url
        })
        Task {
            _ = try? await fileURL()
        }
    }

    init(recording: Recording) {
        kind = .recording(duration: recording.duration, format: recording.format)
        pointSize = recording.pointSize
        capturedAt = recording.capturedAt
        scale = 1
        sourceRecording = recording
        let folder = recording.url.deletingLastPathComponent()
        folderURL = folder
        switch recording.format {
        case .mp4:
            CaptureStorage.setPendingGIF(false, in: folder)
            backing = .ready(recording.url)
        case .gif:
            let gifURL = recording.gifURL
            if FileManager.default.fileExists(atPath: gifURL.path) {
                CaptureStorage.setPendingGIF(false, in: folder)
                backing = .ready(gifURL)
            } else {
                CaptureStorage.setPendingGIF(true, in: folder)
                backing = .ready(recording.url)
                startGIFEncoding(from: recording.url, to: gifURL)
            }
        }
    }

    /// The playable source recording, when one is available (all MP4 recordings
    /// and GIF recordings with their source MP4 still beside them).
    var recording: Recording? {
        sourceRecording
    }

    var recordingDuration: TimeInterval? {
        guard case .recording(let duration, _) = kind else { return nil }
        return duration
    }

    var recordingFormat: RecordingFormat? {
        guard case .recording(_, let format) = kind else { return nil }
        return format
    }

    /// `screenScale` stands in for the pixels per point of a recording,
    /// which its file does not say.
    init(
        restoring file: URL,
        storage: CaptureStorage,
        screenScale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2
    ) throws {
        if file.pathExtension == "mp4" {
            guard let info = RecordingFileInfo(contentsOf: file) else {
                throw CaptureError.cannotReadRecording(file)
            }
            let pointSize = CGSize(
                width: info.pixelSize.width / screenScale,
                height: info.pixelSize.height / screenScale
            )
            let capturedAt = try file.resourceValues(forKeys: [.creationDateKey]).creationDate ?? Date()
            let restored = try storage.restore(file)
            let restoredFolder = restored.deletingLastPathComponent()
            let format: RecordingFormat = CaptureStorage.isPendingGIF(in: restoredFolder) ? .gif : .mp4
            let recording = Recording(
                url: restored,
                pointSize: pointSize,
                duration: info.duration,
                capturedAt: capturedAt,
                format: format
            )
            self.kind = .recording(duration: info.duration, format: format)
            self.scale = screenScale
            self.pointSize = pointSize
            self.capturedAt = capturedAt
            self.sourceRecording = recording
            self.folderURL = restoredFolder
            if format == .gif {
                self.backing = .ready(restored)
                startGIFEncoding(from: recording.url, to: recording.gifURL)
            } else {
                self.backing = .ready(restored)
            }
            return
        }
        if file.pathExtension == "gif" {
            guard let info = GIFFileInfo(contentsOf: file) else {
                throw CaptureError.cannotReadRecording(file)
            }
            let capturedAt = try file.resourceValues(forKeys: [.creationDateKey]).creationDate ?? Date()
            let restored = try storage.restore(file)
            let siblingMP4 = restored.deletingPathExtension().appendingPathExtension("mp4")
            if let mp4Info = RecordingFileInfo(contentsOf: siblingMP4) {
                let pointSize = CGSize(
                    width: mp4Info.pixelSize.width / screenScale,
                    height: mp4Info.pixelSize.height / screenScale
                )
                self.kind = .recording(duration: mp4Info.duration, format: .gif)
                self.scale = screenScale
                self.pointSize = pointSize
                self.capturedAt = capturedAt
                self.sourceRecording = Recording(
                    url: siblingMP4,
                    pointSize: pointSize,
                    duration: mp4Info.duration,
                    capturedAt: capturedAt,
                    format: .gif
                )
            } else {
                self.kind = .recording(duration: info.duration, format: .gif)
                self.scale = screenScale
                self.pointSize = CGSize(
                    width: info.pixelSize.width / screenScale,
                    height: info.pixelSize.height / screenScale
                )
                self.capturedAt = capturedAt
                self.sourceRecording = nil
            }
            self.folderURL = restored.deletingLastPathComponent()
            self.backing = .ready(restored)
            return
        }
        guard try Self.hasPNGEnd(at: file),
              let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              CGImageSourceGetType(source) == UTType.png.identifier as CFString,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else {
            throw CaptureError.cannotReadFile(file)
        }
        let dpi = properties[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
        // PNG stores pixels per metre, so Retina density may round to just under 144 dpi.
        scale = max(1, (dpi / 72).rounded())
        pointSize = CGSize(width: width / scale, height: height / scale)
        capturedAt = try file.resourceValues(forKeys: [.creationDateKey]).creationDate ?? Date()
        kind = .screenshot
        let restored = try storage.restore(file)
        isCutout = getxattr(restored.path, Self.cutoutAttribute, nil, 0, 0, 0) >= 0
        folderURL = restored.deletingLastPathComponent()
        backing = .ready(restored)
    }

    private static func hasPNGEnd(at url: URL) throws -> Bool {
        // ImageIO can decode a partially written PNG and still report success.
        let endChunk = Data([0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        guard size >= endChunk.count else { return false }
        try file.seek(toOffset: size - UInt64(endChunk.count))
        return try file.read(upToCount: endChunk.count) == endChunk
    }

    func file() async throws -> File {
        let url = try await fileURL()
        return File(data: try await Self.readData(from: url), url: url)
    }

    /// Keeps the original if writing fails: it may be the only copy left.
    /// A failed GIF conversion can be retried on the next Copy or Save from
    /// the retained source MP4.
    func fileURL() async throws -> URL {
        switch backing {
        case .ready(let url):
            return url
        case .failed:
            guard let sourceRecording, sourceRecording.format == .gif else {
                throw CaptureError.cannotEncodeGIF
            }
            isPreparingCancelled = false
            startGIFEncoding(from: sourceRecording.url, to: sourceRecording.gifURL, eager: false)
            return try await fileURL()
        case .preparing(let task):
            do {
                let url = try await task.value
                original = nil
                backing = .ready(url)
                return url
            } catch {
                if !(error is CancellationError), sourceRecording?.format == .gif,
                   case .preparing(let current) = backing, current == task {
                    backing = .failed
                }
                throw error
            }
        }
    }

    func screenshot() async throws -> Screenshot {
        let image: CGImage
        if let original {
            image = original.image
        } else {
            image = try await Self.readImage(from: fileURL())
        }
        return Screenshot(image: image, scale: scale, capturedAt: capturedAt, screenFrame: screenFrame, isCutout: isCutout)
    }

    /// A standalone small bitmap, so a preview never retains a full frame,
    /// of `part` of the screenshot (in points, origin at the top-left
    /// corner), or of all of it.
    func thumbnail(of part: CGRect? = nil, maxPixelSize: Int) async throws -> CGImage {
        if case .recording = kind {
            let frame: CGImage
            if let sourceURL = sourceRecording?.url {
                do {
                    frame = try await Self.firstFrame(of: sourceURL, maxPixelSize: part == nil ? maxPixelSize : nil)
                } catch {
                    guard recordingFormat == .gif, let gifURL = readyFileURL else { throw error }
                    frame = try await Self.readImage(from: gifURL, maxPixelSize: part == nil ? maxPixelSize : nil)
                }
            } else {
                frame = try await Self.readImage(from: fileURL(), maxPixelSize: part == nil ? maxPixelSize : nil)
            }
            return try await croppedThumbnail(of: frame, part: part, maxPixelSize: maxPixelSize)
        }
        guard let part else {
            if let original {
                return try await Self.resize(original.image, maxPixelSize: maxPixelSize)
            }
            return try await Self.readImage(from: fileURL(), maxPixelSize: maxPixelSize)
        }
        let screenshot: Screenshot
        if let original {
            screenshot = original
        } else {
            // Read only as large as the part needs to fill the thumbnail. At
            // full size, a tall scroll capture would take hundreds of MB.
            let factor = min(CGFloat(maxPixelSize) / (max(part.width, part.height) * scale), 1)
            let longestSide = max(pointSize.width, pointSize.height) * scale * factor
            let image = try await Self.readImage(from: fileURL(), maxPixelSize: Int(longestSide.rounded(.up)))
            screenshot = Screenshot(image: image, scale: CGFloat(image.width) / pointSize.width, capturedAt: capturedAt)
        }
        let image = screenshot.cropped(to: part)?.image ?? screenshot.image
        return try await Self.resize(image, maxPixelSize: maxPixelSize)
    }

    /// Reads the first frame of the finished GIF file as a thumbnail fallback
    /// when extracting the first frame from the source MP4 failed.
    func gifThumbnail(of part: CGRect? = nil, maxPixelSize: Int) async throws -> CGImage {
        let frame = try await Self.readImage(from: fileURL(), maxPixelSize: part == nil ? maxPixelSize : nil)
        return try await croppedThumbnail(of: frame, part: part, maxPixelSize: maxPixelSize)
    }

    private func croppedThumbnail(of frame: CGImage, part: CGRect?, maxPixelSize: Int) async throws -> CGImage {
        guard let part else { return frame }
        let screenshot = Screenshot(image: frame, scale: CGFloat(frame.width) / pointSize.width, capturedAt: capturedAt)
        return try await Self.resize(screenshot.cropped(to: part)?.image ?? frame, maxPixelSize: maxPixelSize)
    }

    @concurrent
    private static func readData(from url: URL) async throws -> Data {
        try Data(contentsOf: url)
    }

    @concurrent
    private static func readImage(from url: URL, maxPixelSize: Int? = nil) async throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw CaptureError.cannotReadFile(url)
        }
        let image: CGImage?
        if let maxPixelSize {
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(source, 0, [
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        }
        guard let image else { throw CaptureError.cannotReadFile(url) }
        return image
    }

    /// The recording's first frame, as large as it is, or with its longer
    /// side at most `maxPixelSize`.
    @concurrent
    private static func firstFrame(of url: URL, maxPixelSize: Int?) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        if let maxPixelSize {
            generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        }
        do {
            return try await generator.image(at: .zero).image
        } catch {
            throw CaptureError.cannotReadRecording(url)
        }
    }

    @concurrent
    private static func resize(_ image: CGImage, maxPixelSize: Int) async throws -> CGImage {
        let factor = min(CGFloat(maxPixelSize) / CGFloat(max(image.width, image.height)), 1)
        let width = max(Int((CGFloat(image.width) * factor).rounded()), 1)
        let height = max(Int((CGFloat(image.height) * factor).rounded()), 1)
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw CaptureError.cannotEncodeImage
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let thumbnail = context.makeImage() else { throw CaptureError.cannotEncodeImage }
        return thumbnail
    }

    // MARK: - Working files

    /// Encodes `sourceURL` off the main thread, then checks cancellation and
    /// publishes `gifURL` synchronously on `MainActor` so ownership handoff to
    /// the player can never race with publishing a stale GIF.
    private func startGIFEncoding(from sourceURL: URL, to gifURL: URL, eager: Bool = true) {
        let folder = gifURL.deletingLastPathComponent()
        backing = .preparing(Task { [weak self] in
            let temp = folder.appending(path: "encoding-\(UUID().uuidString).gif")
            do {
                try await GIFEncoder.encode(from: sourceURL, to: temp)
                guard let self, !self.isPreparingCancelled, !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: temp)
                    throw CancellationError()
                }
                try RecordingFiles.publishTemporaryGIF(temp, to: gifURL)
                CaptureStorage.setPendingGIF(false, in: folder)
                return gifURL
            } catch {
                try? FileManager.default.removeItem(at: temp)
                if error is CancellationError || error is CaptureError {
                    throw error
                }
                throw CaptureError.cannotEncodeGIF
            }
        })
        if eager {
            Task {
                _ = try? await fileURL()
            }
        }
    }

    /// Cancels background GIF encoding without removing the source video, e.g.
    /// when opening the recording in the player.
    func cancelPreparing() {
        isPreparingCancelled = true
        if case .preparing(let task) = backing {
            task.cancel()
        }
    }

    /// Removes the source MP4 beside a delivered GIF so only the delivered GIF
    /// remains on disk until quit.
    func removeSourceVideoAfterDelivery() {
        guard let sourceRecording, sourceRecording.format == .gif else { return }
        CaptureStorage.setPendingGIF(false, in: sourceRecording.url.deletingLastPathComponent())
        try? FileManager.default.removeItem(at: sourceRecording.url)
        self.sourceRecording = nil
    }

    /// Deletes the working file after delivery or discard. If the file is
    /// still being written, this waits for that first; otherwise the file
    /// would appear after it was meant to be deleted.
    func removeFile() async {
        let folder: URL?
        switch backing {
        case .ready(let url):
            folder = folderURL ?? url.deletingLastPathComponent()
        case .failed:
            folder = folderURL
        case .preparing(let task):
            if sourceRecording != nil {
                isPreparingCancelled = true
                task.cancel()
            }
            let url = try? await task.value
            folder = folderURL ?? url?.deletingLastPathComponent()
        }
        if let folder {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    @concurrent
    private static func write(_ data: Data, to url: URL, isCutout: Bool) async throws {
        try data.write(to: url)
        if isCutout {
            setxattr(url.path, cutoutAttribute, nil, 0, 0, 0)
        }
    }
}
