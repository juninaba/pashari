import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Pashari

struct GIFScheduleTests {
    private func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 600)
    }

    private func range(_ start: Double, _ end: Double) -> CMTimeRange {
        CMTimeRange(start: time(start), end: time(end))
    }

    @Test func outputSizeScalesDownLargeRecordingsAndNeverUpscalesSmallOnes() {
        #expect(GIFEncoder.outputSize(for: CGSize(width: 3840, height: 2160)) == (width: 1280, height: 720))
        #expect(GIFEncoder.outputSize(for: CGSize(width: 1000, height: 2000)) == (width: 640, height: 1280))
        #expect(GIFEncoder.outputSize(for: CGSize(width: 640, height: 480)) == (width: 640, height: 480))
        #expect(GIFEncoder.outputSize(for: CGSize(width: 1280, height: 800)) == (width: 1280, height: 800))
    }

    @Test func planFramesPreservesVariableCadenceAndTotalDuration() {
        let staticPlan = GIFEncoder.planFrames(
            timestamps: [time(0)],
            range: range(0, 3)
        )
        #expect(staticPlan == [GIFEncoder.PlannedFrame(sourceTime: time(0), delayCentiseconds: 300)])

        let twoFrames = GIFEncoder.planFrames(
            timestamps: [time(0), time(0.5)],
            range: range(0, 2)
        )
        #expect(twoFrames == [
            GIFEncoder.PlannedFrame(sourceTime: time(0), delayCentiseconds: 50),
            GIFEncoder.PlannedFrame(sourceTime: time(0.5), delayCentiseconds: 150),
        ])
    }

    @Test func planFramesCapsHighFrameRateWithoutCumulativeDrift() {
        let timestamps = (0..<60).map { time(Double($0) / 60.0) }

        let plan = GIFEncoder.planFrames(
            timestamps: timestamps,
            range: range(0, 1),
            maxFramesPerSecond: 15
        )

        #expect(plan.count == 15)
        #expect(plan.allSatisfy { $0.delayCentiseconds >= GIFEncoder.minimumDelayCentiseconds })
        #expect(plan.reduce(0) { $0 + $1.delayCentiseconds } == 100)
    }

    @Test func planFramesKeepsSettledFrameAfterARapidBurst() {
        // Screen changes at 30 ms (faster than 15 fps) then stays still for ~2 s.
        let plan = GIFEncoder.planFrames(
            timestamps: [time(0), time(0.03)],
            range: range(0, 2),
            maxFramesPerSecond: 15
        )

        #expect(plan.count == 2)
        #expect(plan[0].sourceTime == time(0))
        #expect(plan[1].sourceTime == time(0.03))
        #expect(plan.reduce(0) { $0 + $1.delayCentiseconds } == 200)
    }

    @Test func planFramesHandlesTrimStartingInTheMiddleOfAStillFrame() {
        let plan = GIFEncoder.planFrames(
            timestamps: [time(0), time(5)],
            range: range(2, 3)
        )

        #expect(plan == [GIFEncoder.PlannedFrame(sourceTime: time(0), delayCentiseconds: 100)])
    }

    @Test func planFramesReturnsEmptyWhenNoFramesCoverTheRange() {
        #expect(GIFEncoder.planFrames(timestamps: [], range: range(0, 1)).isEmpty)
        #expect(GIFEncoder.planFrames(timestamps: [time(2)], range: range(0, 1)).isEmpty)
        #expect(GIFEncoder.planFrames(timestamps: [time(0)], range: range(1, 1)).isEmpty)
    }

    @Test func budgetedPlanAndSizeLeavesNormalClipsUntouchedAndCapsLongHighMotionClips() {
        // 10 s at 15 fps and 1280x720 fits comfortably within both budgets.
        let tenSec = (0..<150).map { time(Double($0) / 15.0) }
        let normal = GIFEncoder.budgetedPlanAndSize(
            timestamps: tenSec,
            range: range(0, 10),
            pixelSize: CGSize(width: 2560, height: 1440)
        )
        #expect(normal.frames.count == 150)
        #expect(normal.size == (width: 1280, height: 720))

        // 5-minute sparse recording (30 changes) keeps full 1280x720 and all changes.
        let sparse = (0..<30).map { time(Double($0) * 10.0) }
        let sparseResult = GIFEncoder.budgetedPlanAndSize(
            timestamps: sparse,
            range: range(0, 300),
            pixelSize: CGSize(width: 3840, height: 2160)
        )
        #expect(sparseResult.frames.count == 30)
        #expect(sparseResult.size == (width: 1280, height: 720))

        // 5-minute continuous motion (15 fps = 4,500 timestamps) is strictly bounded in frame count and total pixels.
        let fiveMinBusy = (0..<4500).map { time(Double($0) / 15.0) }
        let capped = GIFEncoder.budgetedPlanAndSize(
            timestamps: fiveMinBusy,
            range: range(0, 300),
            pixelSize: CGSize(width: 3840, height: 2160)
        )
        #expect(capped.frames.count <= GIFEncoder.maximumFrameCount)
        let totalPixels = capped.frames.count * capped.size.width * capped.size.height
        #expect(totalPixels <= GIFEncoder.maximumTotalPixels)
        #expect(abs(Double(capped.frames.reduce(0) { $0 + $1.delayCentiseconds }) / 100.0 - 300.0) < 0.05)

        // Clips longer than maximumFrameCount seconds drop below 1 fps to enforce the frame cap strictly.
        let tenMinBusy = (0..<1200).map { time(Double($0) * 0.5) }
        let tenMinCapped = GIFEncoder.budgetedPlanAndSize(
            timestamps: tenMinBusy,
            range: range(0, 600),
            pixelSize: CGSize(width: 2560, height: 1440)
        )
        #expect(tenMinCapped.frames.count <= GIFEncoder.maximumFrameCount)
        #expect(tenMinCapped.frames.count * tenMinCapped.size.width * tenMinCapped.size.height <= GIFEncoder.maximumTotalPixels)
        #expect(abs(Double(tenMinCapped.frames.reduce(0) { $0 + $1.delayCentiseconds }) / 100.0 - 600.0) < 0.05)

        // Multi-chunk delays exceeding UInt16.max cs still collapse to the frame cap when representable.
        let longChunked = GIFEncoder.budgetedPlanAndSize(
            timestamps: [time(0), time(680)],
            range: range(0, 1500),
            pixelSize: CGSize(width: 640, height: 480),
            maximumFrameCount: 3
        )
        #expect(longChunked.frames.count == 3)
        #expect(longChunked.frames.allSatisfy { $0.delayCentiseconds <= GIFEncoder.maximumDelayCentiseconds })
        #expect(longChunked.frames.reduce(0) { $0 + $1.delayCentiseconds } == 150_000)

        // Exact 1-cs remainder past UInt16.max does not pad total duration or break a 2-frame cap.
        let exactTwoChunks = GIFEncoder.budgetedPlanAndSize(
            timestamps: [time(0), time(655.36)],
            range: range(0, 1310.70),
            pixelSize: CGSize(width: 640, height: 480),
            maximumFrameCount: 2
        )
        #expect(exactTwoChunks.frames.count == 2)
        #expect(exactTwoChunks.frames.allSatisfy {
            $0.delayCentiseconds >= GIFEncoder.minimumDelayCentiseconds
                && $0.delayCentiseconds <= GIFEncoder.maximumDelayCentiseconds
        })
        #expect(exactTwoChunks.frames.reduce(0) { $0 + $1.delayCentiseconds } == 131_070)

        // A frame starting 1 cs before the end is dropped rather than padded past total duration.
        let tailOneCentisecond = GIFEncoder.budgetedPlanAndSize(
            timestamps: [time(0), time(1310.69)],
            range: range(0, 1310.70),
            pixelSize: CGSize(width: 640, height: 480),
            maximumFrameCount: 2
        )
        #expect(tailOneCentisecond.frames.count == 2)
        #expect(tailOneCentisecond.frames.reduce(0) { $0 + $1.delayCentiseconds } == 131_070)
    }
}

@MainActor
struct GIFEncoderTests {
    @Test func encodingAnMP4ProducesALoopingGIFWithExpectedFramesDelaysColorsAndOrientation() async throws {
        let mp4URL = try TestVideos.temporaryURL()
        defer { try? FileManager.default.removeItem(at: mp4URL.deletingLastPathComponent()) }
        let gifURL = RecordingFiles.gifURL(for: mp4URL)
        let gray = TestImages.RGBA(red: 128, green: 128, blue: 128, alpha: 255)

        // Frame 0: top half blue, bottom half red (checks upright orientation).
        // Frame 1 at 0.5 s: solid gray.
        let writer = try RecordingWriter(url: mp4URL, width: 64, height: 48, isRealTime: false)
        let split = makeTwoToneFrame(width: 64, height: 48, top: .blue, bottom: .red)
        #expect(try writer.append(split, at: TestVideos.time(0)) == .appended)
        #expect(try writer.append(TestVideos.frame(width: 64, height: 48, color: gray), at: TestVideos.time(0.5)) == .appended)
        _ = try await TestVideos.finish(writer, at: 1.0)

        try await GIFEncoder.encode(from: mp4URL, to: gifURL)

        let info = try #require(GIFFileInfo(contentsOf: gifURL))
        #expect(info.pixelSize == CGSize(width: 64, height: 48))
        #expect(abs(info.duration - 1.0) < 0.02)

        let source = try #require(CGImageSourceCreateWithURL(gifURL as CFURL, nil))
        #expect(CGImageSourceGetType(source) == UTType.gif.identifier as CFString)
        #expect(CGImageSourceGetCount(source) == 2)

        let containerProps = try #require(CGImageSourceCopyProperties(source, nil) as? [CFString: Any])
        let gifContainer = try #require(containerProps[kCGImagePropertyGIFDictionary] as? [CFString: Any])
        #expect((gifContainer[kCGImagePropertyGIFLoopCount] as? NSNumber)?.intValue == 0)

        let frame0 = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let frame1 = try #require(CGImageSourceCreateImageAtIndex(source, 1, nil))
        #expect(TestImages.pixel(of: frame0, x: 32, y: 10).isClose(to: .blue, within: 12))
        #expect(TestImages.pixel(of: frame0, x: 32, y: 38).isClose(to: .red, within: 12))
        #expect(TestImages.pixel(of: frame1, x: 32, y: 24).isClose(to: gray, within: 12))
    }

    @Test func encodingScalesDownRecordingsLargerThanMaximumSide() async throws {
        let mp4URL = try TestVideos.temporaryURL()
        defer { try? FileManager.default.removeItem(at: mp4URL.deletingLastPathComponent()) }
        let gifURL = RecordingFiles.gifURL(for: mp4URL)
        try await TestVideos.makeMP4(at: mp4URL, width: 320, height: 160, frames: [(.blue, 0)], end: 0.5)

        try await GIFEncoder.encode(from: mp4URL, to: gifURL, maximumSide: 160)

        let info = try #require(GIFFileInfo(contentsOf: gifURL))
        #expect(info.pixelSize == CGSize(width: 160, height: 80))
    }

    @Test func encodingARangeKeepsOnlyTheTrimmedFramesAndColors() async throws {
        let mp4URL = try TestVideos.temporaryURL()
        defer { try? FileManager.default.removeItem(at: mp4URL.deletingLastPathComponent()) }
        let gifURL = RecordingFiles.gifURL(for: mp4URL)
        let green = TestImages.RGBA(red: 0, green: 200, blue: 0, alpha: 255)
        let gray = TestImages.RGBA(red: 128, green: 128, blue: 128, alpha: 255)
        try await TestVideos.makeMP4(
            at: mp4URL,
            frames: [(.blue, 0), (.red, 0.5), (green, 1.0), (gray, 1.5)],
            end: 2.0
        )

        try await GIFEncoder.encode(
            from: mp4URL,
            range: CMTimeRange(
                start: CMTime(value: 300, timescale: 600),
                end: CMTime(value: 900, timescale: 600)
            ),
            to: gifURL
        )

        let info = try #require(GIFFileInfo(contentsOf: gifURL))
        #expect(abs(info.duration - 1.0) < 0.02)
        let source = try #require(CGImageSourceCreateWithURL(gifURL as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 2)
        let first = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let second = try #require(CGImageSourceCreateImageAtIndex(source, 1, nil))
        #expect(TestImages.pixel(of: first, x: 32, y: 24).isClose(to: .red, within: 12))
        #expect(TestImages.pixel(of: second, x: 32, y: 24).isClose(to: green, within: 12))
    }

    @Test func encodingPastTheEndFailsAndLeavesNoPartialFile() async throws {
        let mp4URL = try TestVideos.temporaryURL()
        defer { try? FileManager.default.removeItem(at: mp4URL.deletingLastPathComponent()) }
        let gifURL = RecordingFiles.gifURL(for: mp4URL)
        try await TestVideos.makeMP4(at: mp4URL, frames: [(.blue, 0)], end: 1.0)

        await #expect(throws: CaptureError.self) {
            try await GIFEncoder.encode(
                from: mp4URL,
                range: CMTimeRange(start: CMTime(value: 5, timescale: 1), end: CMTime(value: 6, timescale: 1)),
                to: gifURL
            )
        }
        #expect(!FileManager.default.fileExists(atPath: gifURL.path))
    }

    @Test func gifFileInfoRejectsTruncatedAndInvalidFiles() async throws {
        let mp4URL = try TestVideos.temporaryURL()
        defer { try? FileManager.default.removeItem(at: mp4URL.deletingLastPathComponent()) }
        let gifURL = RecordingFiles.gifURL(for: mp4URL)
        try await TestVideos.makeMP4(at: mp4URL, frames: [(.blue, 0)], end: 0.5)
        try await GIFEncoder.encode(from: mp4URL, to: gifURL)

        #expect(GIFFileInfo(contentsOf: gifURL) != nil)

        // Removing the trailing 0x3B byte invalidates the GIF.
        let data = try Data(contentsOf: gifURL)
        try data.dropLast().write(to: gifURL)
        #expect(GIFFileInfo(contentsOf: gifURL) == nil)

        try Data("not a gif".utf8).write(to: gifURL)
        #expect(GIFFileInfo(contentsOf: gifURL) == nil)
        #expect(!GIFFileInfo.isValidGIF(at: gifURL))
    }

    @Test func encodingAt15FPSPreservesSub100msFrameDelays() async throws {
        let mp4URL = try TestVideos.temporaryURL()
        defer { try? FileManager.default.removeItem(at: mp4URL.deletingLastPathComponent()) }
        let gifURL = RecordingFiles.gifURL(for: mp4URL)
        let frames = (0..<15).map { index in
            (
                color: TestImages.RGBA(red: UInt8(index * 16), green: 80, blue: 200, alpha: 255),
                time: Double(index) / 15.0
            )
        }
        try await TestVideos.makeMP4(at: mp4URL, width: 64, height: 48, frames: frames, end: 1.0)

        try await GIFEncoder.encode(from: mp4URL, to: gifURL)

        let source = try #require(CGImageSourceCreateWithURL(gifURL as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 15)
        var delays: [Double] = []
        for index in 0..<15 {
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
            let gif = try #require(props[kCGImagePropertyGIFDictionary] as? [CFString: Any])
            let delay = try #require((gif[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue)
            delays.append(delay)
        }
        #expect(delays.allSatisfy { $0 >= 0.05 && $0 < 0.1 })
        #expect(abs(delays.reduce(0, +) - 1.0) < 0.02)
    }

    private func makeTwoToneFrame(
        width: Int,
        height: Int,
        top: TestImages.RGBA,
        bottom: TestImages.RGBA
    ) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]]
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
        let frame = buffer!
        CVBufferSetAttachment(
            frame,
            kCVImageBufferCGColorSpaceKey,
            CGColorSpace(name: CGColorSpace.sRGB)!,
            .shouldPropagate
        )
        CVPixelBufferLockBaseAddress(frame, [])
        let bytesPerRow = CVPixelBufferGetBytesPerRow(frame)
        let pixels = CVPixelBufferGetBaseAddress(frame)!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            let color = y < height / 2 ? top : bottom
            for x in 0..<width {
                let offset = y * bytesPerRow + x * 4
                pixels[offset] = color.blue
                pixels[offset + 1] = color.green
                pixels[offset + 2] = color.red
                pixels[offset + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(frame, [])
        return frame
    }
}

@MainActor
struct GIFThumbnailAndPlayerTests {
    @Test func aGIFCardShowsGIFTagAndOmitsPlayOnlyWhenNoSourceMP4Exists() {
        let playableCard = ThumbnailCardView(
            imageSize: CGSize(width: 400, height: 300),
            duration: 12.4,
            recordingFormat: .gif,
            canPlay: true
        )
        let playableButtons = playableCard.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }
        #expect(playableButtons.map { $0.accessibilityLabel() } == [
            String(localized: "Copy"), String(localized: "Save"), String(localized: "Play"), String(localized: "Close"),
        ])
        #expect(playableCard.recordingFormat == .gif)
        #expect(ThumbnailCardView.durationTagText(12.4, format: .gif) == "GIF 0:12")
        #expect(ThumbnailCardView.durationTagText(12.4, format: .mp4) == "0:12")

        let standaloneCard = ThumbnailCardView(
            imageSize: CGSize(width: 400, height: 300),
            duration: 4.0,
            recordingFormat: .gif,
            canPlay: false
        )
        let standaloneButtons = standaloneCard.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton }
        #expect(standaloneButtons.map { $0.accessibilityLabel() } == [
            String(localized: "Copy"), String(localized: "Save"), String(localized: "Close"),
        ])
    }

    @Test func copyingAGIFRecordingFromThumbnailEncodesCopiesGIFAndDeletesSourceMP4() async throws {
        let sample = try await SampleRecording(format: .gif)
        defer { sample.remove() }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let controller = ThumbnailController(
            storage: sample.storage,
            showError: { error, _ in Issue.record(error) },
            pasteboard: pasteboard
        )
        controller.show(sample.recording)
        let card = try #require(controller.cards.first)

        card.onCopy?()
        for _ in 0..<400 where controller.hasPendingCaptures {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(!controller.hasPendingCaptures)
        let copied = try #require(pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])
        #expect(copied == [sample.recording.gifURL])
        #expect(FileManager.default.fileExists(atPath: sample.recording.gifURL.path))
        #expect(!FileManager.default.fileExists(atPath: sample.recording.url.path))
        #expect(GIFFileInfo(contentsOf: sample.recording.gifURL) != nil)
        sample.storage.removeFiles()
        #expect(!FileManager.default.fileExists(atPath: sample.recording.gifURL.path))
    }

    @Test func savingAGIFRecordingFromThumbnailMovesGIFIntoFolderAndCleansUpWorkingDirectory() async throws {
        let sample = try await SampleRecording(format: .gif)
        defer { sample.remove() }
        let destination = sample.root.appending(path: "saved")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let controller = ThumbnailController(
            storage: sample.storage,
            saveDirectory: { destination },
            showError: { error, _ in Issue.record(error) }
        )
        controller.show(sample.recording)
        let card = try #require(controller.cards.first)

        let workingFolder = sample.recording.url.deletingLastPathComponent()
        card.onSave?()
        for _ in 0..<400 where controller.hasPendingCaptures || FileManager.default.fileExists(atPath: workingFolder.path) {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(!controller.hasPendingCaptures)
        let saved = destination.appending(path: sample.recording.gifURL.lastPathComponent)
        #expect(FileManager.default.fileExists(atPath: saved.path))
        #expect(GIFFileInfo(contentsOf: saved) != nil)
        #expect(!FileManager.default.fileExists(atPath: workingFolder.path))
    }

    @Test func playingAGIFRecordingHandsItsSourceMP4AndGIFFormatToThePlayer() async throws {
        let sample = try await SampleRecording(format: .gif)
        defer { sample.remove() }
        let controller = ThumbnailController(storage: sample.storage)
        var played: Recording?
        controller.onPlay = { played = $0 }
        controller.show(sample.recording)
        let card = try #require(controller.cards.first)

        card.onPlay?()

        let recording = try #require(played)
        #expect(recording.url == sample.recording.url)
        #expect(recording.format == .gif)
        #expect(!controller.hasPendingCaptures)
        #expect(FileManager.default.fileExists(atPath: sample.recording.url.path))
    }

    @Test func aGIFThumbnailShowsConvertingStatusUntilReadyAndSurfacesEncodingErrors() async throws {
        // Normal GIF recording transitions from converting tag to GIF duration tag once ready.
        do {
            let sample = try await SampleRecording(format: .gif)
            defer { sample.remove() }
            let controller = ThumbnailController(
                storage: sample.storage,
                showError: { error, _ in Issue.record(error) }
            )
            controller.show(sample.recording)
            let card = try #require(controller.cards.first)

            for _ in 0..<400 where card.isConvertingGIF {
                try await Task.sleep(for: .milliseconds(10))
            }

            #expect(!card.isConvertingGIF)
            #expect(card.durationTagDisplayText == "GIF 0:01")
            #expect(card.previewView.fileURL?() == sample.recording.gifURL)
            card.onClose?()
        }

        // Corrupt source video surfaces GIF conversion error on the thumbnail without needing Copy/Save.
        do {
            let storage = try TestStorage()
            defer { storage.remove() }
            let folder = try storage.storage.makeCaptureDirectory()
            let badMP4 = folder.appending(path: ScreenshotWriter.fileName(capturedAt: Date(), pathExtension: "mp4"))
            try Data("not a video".utf8).write(to: badMP4)
            let recording = Recording(
                url: badMP4,
                pointSize: CGSize(width: 200, height: 120),
                duration: 1.0,
                capturedAt: Date(),
                format: .gif
            )
            var errorTitles: [String] = []
            let controller = ThumbnailController(
                storage: storage.storage,
                showError: { _, title in errorTitles.append(title) }
            )
            controller.show(recording)
            let card = try #require(controller.cards.first)

            let expectedTitle = String(localized: "The recording could not be converted to GIF")
            for _ in 0..<200 where errorTitles.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            // Give the parallel preview task time to settle and verify no duplicate alert fires.
            try await Task.sleep(for: .milliseconds(50))

            #expect(errorTitles == [expectedTitle])
            #expect(!card.isConvertingGIF)
            card.onClose?()
        }

        // Clicking Save while a failing GIF conversion runs reports only one alert.
        do {
            let storage = try TestStorage()
            defer { storage.remove() }
            let folder = try storage.storage.makeCaptureDirectory()
            let badMP4 = folder.appending(path: ScreenshotWriter.fileName(capturedAt: Date(), pathExtension: "mp4"))
            try Data("not a video".utf8).write(to: badMP4)
            let recording = Recording(
                url: badMP4,
                pointSize: CGSize(width: 200, height: 120),
                duration: 1.0,
                capturedAt: Date(),
                format: .gif
            )
            var errorTitles: [String] = []
            let controller = ThumbnailController(
                storage: storage.storage,
                saveDirectory: { storage.root },
                showError: { _, title in errorTitles.append(title) }
            )
            controller.show(recording)
            let card = try #require(controller.cards.first)
            card.onSave?()

            for _ in 0..<200 where errorTitles.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            try await Task.sleep(for: .milliseconds(50))

            #expect(errorTitles.count == 1)
            #expect(!card.isConvertingGIF)
            card.onClose?()
        }
    }

    @Test func aFailedGIFConversionCanBeRetriedBySavingAgainFromTheThumbnail() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let destination = storage.root.appending(path: "saved")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let folder = try storage.storage.makeCaptureDirectory()
        let mp4URL = folder.appending(path: ScreenshotWriter.fileName(capturedAt: Date(), pathExtension: "mp4"))
        try Data("not a video".utf8).write(to: mp4URL)
        let recording = Recording(
            url: mp4URL,
            pointSize: CGSize(width: 64, height: 48),
            duration: 1.0,
            capturedAt: Date(),
            format: .gif
        )
        var errors = 0
        let controller = ThumbnailController(
            storage: storage.storage,
            saveDirectory: { destination },
            showError: { _, _ in errors += 1 }
        )
        controller.show(recording)
        let card = try #require(controller.cards.first)

        for _ in 0..<200 where errors == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(errors == 1)
        #expect(!card.isConvertingGIF)

        // Replace with a valid MP4 (simulating recovery from a transient failure) and retry Save.
        try FileManager.default.removeItem(at: mp4URL)
        try await TestVideos.makeMP4(at: mp4URL, width: 64, height: 48, frames: [(.blue, 0), (.red, 0.5)], end: 1.0)
        card.onSave?()
        for _ in 0..<400 where controller.hasPendingCaptures || FileManager.default.fileExists(atPath: folder.path) {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(!controller.hasPendingCaptures)
        let saved = destination.appending(path: recording.gifURL.lastPathComponent)
        #expect(GIFFileInfo(contentsOf: saved) != nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func aSupersededGIFCopyPreservesClipboardSourceVideoAndClearsConvertingState() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let folder = try storage.storage.makeCaptureDirectory()
        let mp4URL = folder.appending(path: ScreenshotWriter.fileName(capturedAt: Date(), pathExtension: "mp4"))
        try Data("not a video".utf8).write(to: mp4URL)
        let recording = Recording(
            url: mp4URL,
            pointSize: CGSize(width: 64, height: 48),
            duration: 1.0,
            capturedAt: Date(),
            format: .gif
        )
        var errors = 0
        var textFeedback: [TextCaptureFeedback] = []
        let controller = ThumbnailController(
            storage: storage.storage,
            showError: { _, _ in errors += 1 },
            pasteboard: pasteboard,
            recognizeText: { _ in "OCR wins" },
            showTextFeedback: { textFeedback.append($0) }
        )
        defer {
            for openCard in controller.cards {
                openCard.onClose?()
            }
        }
        controller.show(recording)
        let gifCard = try #require(controller.cards.first)

        // Wait for the initial background conversion to fail so only deliver() manages the retry state.
        for _ in 0..<200 where errors == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(errors == 1)
        #expect(!gifCard.isConvertingGIF)

        controller.show(Screenshot(image: TestImages.make(width: 40, height: 30), scale: 1, capturedAt: Date()))
        let screenshotCard = try #require(controller.cards.first)
        #expect(screenshotCard !== gifCard)

        // Replace with a valid MP4, start a retried GIF Copy, and immediately supersede it with Copy Text.
        try FileManager.default.removeItem(at: mp4URL)
        try await TestVideos.makeMP4(at: mp4URL, width: 64, height: 48, frames: [(.blue, 0), (.red, 0.5)], end: 1.0)
        let gifButtons = { gifCard.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton } }

        gifCard.onCopy?()
        #expect(gifCard.isConvertingGIF)
        screenshotCard.onCopyText?()

        for _ in 0..<400 where textFeedback.isEmpty || gifCard.isConvertingGIF || !gifButtons().allSatisfy({ $0.isEnabled }) {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(errors == 1)
        #expect(textFeedback == [.copied])
        #expect(pasteboard.string(forType: .string) == "OCR wins")
        #expect((pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []).isEmpty)
        #expect(FileManager.default.fileExists(atPath: mp4URL.path))
        #expect(GIFFileInfo(contentsOf: recording.gifURL) != nil)
        #expect(controller.cards.contains { $0 === gifCard })
        #expect(!gifCard.isConvertingGIF)
        #expect(gifCard.durationTagDisplayText == "GIF 0:01")
        #expect(gifButtons().allSatisfy { $0.isEnabled })

        // A subsequent Copy on the GIF card now delivers the GIF and removes its source MP4.
        gifCard.onCopy?()
        for _ in 0..<400 where controller.cards.contains(where: { $0 === gifCard }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] == [recording.gifURL])
        #expect(!FileManager.default.fileExists(atPath: mp4URL.path))
        screenshotCard.onClose?()
    }

    @Test func switchingAnMP4ToGIFAndTrimmingInThePlayerSavesTheTrimmedGIF() async throws {
        let sample = try await SampleRecording(format: .mp4)
        defer { sample.remove() }
        let destination = sample.root.appending(path: "saved")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let player = RecordingPlayerWindowController(
            recording: sample.recording,
            storage: sample.storage,
            saveDirectory: { destination },
            showError: { error, _ in Issue.record(error) }
        )
        let results = PlayerResults()
        player.onClose = { results.values.append($0) }

        #expect(player.model.format == .mp4)
        player.model.format = .gif
        player.trim(to: CMTimeRange(start: CMTime(value: 300, timescale: 600), end: CMTime(value: 600, timescale: 600)))
        player.saveDocument(nil)
        try await results.waitForOne()

        let saved = destination.appending(path: sample.recording.gifURL.lastPathComponent)
        let info = try #require(GIFFileInfo(contentsOf: saved))
        #expect(abs(info.duration - 0.5) < 0.02)
        let source = try #require(CGImageSourceCreateWithURL(saved as CFURL, nil))
        let first = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(TestImages.pixel(of: first, x: 200, y: 120).isClose(to: .red, within: 12))
        #expect(!FileManager.default.fileExists(atPath: sample.recording.url.deletingLastPathComponent().path))
    }

    @Test func copyingATrimmedGIFInThePlayerPutsTheTrimmedGIFOnTheClipboardAndDeletesTheSourceMP4() async throws {
        let sample = try await SampleRecording(format: .gif)
        defer { sample.remove() }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let player = RecordingPlayerWindowController(
            recording: sample.recording,
            storage: sample.storage,
            pasteboard: pasteboard,
            showError: { error, _ in Issue.record(error) }
        )
        let results = PlayerResults()
        player.onClose = { results.values.append($0) }

        #expect(player.model.format == .gif)
        player.trim(to: CMTimeRange(start: CMTime(value: 300, timescale: 600), end: CMTime(value: 600, timescale: 600)))
        player.copyRecording(nil)
        try await results.waitForOne()

        #expect(results.values.first! == nil)
        let copied = try #require(pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])
        let copiedURL = try #require(copied.first)
        #expect(copied.count == 1)
        #expect(copiedURL.lastPathComponent == sample.recording.gifURL.lastPathComponent)
        #expect(copiedURL.path.hasPrefix(sample.storage.directory.path))
        let info = try #require(GIFFileInfo(contentsOf: copiedURL))
        #expect(abs(info.duration - 0.5) < 0.02)
        #expect(!FileManager.default.fileExists(atPath: sample.recording.url.deletingLastPathComponent().path))
        // Normal quit cleans up the delivered GIF folder.
        sample.storage.removeFiles()
        #expect(!FileManager.default.fileExists(atPath: copiedURL.path))
    }

    @Test func closingPlayerAfterSwitchingFormatReturnsTheNewFormatAndCleansStaleGIFWhenSwitchingToMP4() async throws {
        // MP4 -> GIF
        do {
            let sample = try await SampleRecording(format: .mp4)
            defer { sample.remove() }
            let player = RecordingPlayerWindowController(
                recording: sample.recording,
                storage: sample.storage,
                showError: { error, _ in Issue.record(error) }
            )
            let results = PlayerResults()
            player.onClose = { results.values.append($0) }

            player.model.format = .gif
            player.window.close()
            try await results.waitForOne()

            let returned = try #require(results.values.first ?? nil)
            #expect(returned.format == .gif)
            #expect(returned.url == sample.recording.url)
        }

        // GIF -> MP4 removes existing companion GIF
        do {
            let sample = try await SampleRecording(format: .gif)
            defer { sample.remove() }
            try await RecordingFiles.exportGIF(sample.recording.url, to: sample.recording.gifURL)
            #expect(FileManager.default.fileExists(atPath: sample.recording.gifURL.path))

            let player = RecordingPlayerWindowController(
                recording: sample.recording,
                storage: sample.storage,
                showError: { error, _ in Issue.record(error) }
            )
            let results = PlayerResults()
            player.onClose = { results.values.append($0) }

            player.model.format = .mp4
            player.window.close()
            try await results.waitForOne()

            let returned = try #require(results.values.first ?? nil)
            #expect(returned.format == .mp4)
            #expect(!FileManager.default.fileExists(atPath: sample.recording.gifURL.path))
            #expect(FileManager.default.fileExists(atPath: sample.recording.url.path))
        }

        // Trimming a GIF with a cached untrimmed GIF removes the stale GIF and sets the pending marker.
        do {
            let sample = try await SampleRecording(format: .gif)
            defer { sample.remove() }
            try await RecordingFiles.exportGIF(sample.recording.url, to: sample.recording.gifURL)
            #expect(FileManager.default.fileExists(atPath: sample.recording.gifURL.path))

            let player = RecordingPlayerWindowController(
                recording: sample.recording,
                storage: sample.storage,
                showError: { error, _ in Issue.record(error) }
            )
            let results = PlayerResults()
            player.onClose = { results.values.append($0) }

            player.trim(to: CMTimeRange(start: CMTime(value: 300, timescale: 600), end: CMTime(value: 600, timescale: 600)))
            player.window.close()
            try await results.waitForOne()

            let returned = try #require(results.values.first ?? nil)
            #expect(returned.format == .gif)
            #expect(abs(returned.duration - 0.5) < 0.02)
            #expect(!FileManager.default.fileExists(atPath: sample.recording.gifURL.path))
            #expect(CaptureStorage.isPendingGIF(in: sample.recording.url.deletingLastPathComponent()))
        }

        // If removing the cached untrimmed GIF fails while the folder remains writable,
        // trimming aborts before replacing the source MP4.
        do {
            let sample = try await SampleRecording(format: .gif)
            defer { sample.remove() }
            try await RecordingFiles.exportGIF(sample.recording.url, to: sample.recording.gifURL)
            var errors = 0
            let player = RecordingPlayerWindowController(
                recording: sample.recording,
                storage: sample.storage,
                showError: { _, _ in errors += 1 }
            )
            let results = PlayerResults()
            player.onClose = { results.values.append($0) }

            player.trim(to: CMTimeRange(start: CMTime(value: 300, timescale: 600), end: CMTime(value: 600, timescale: 600)))
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: sample.recording.gifURL.path)
            defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: sample.recording.gifURL.path) }
            player.window.close()
            try await results.waitForOne()

            #expect(errors == 1)
            let returned = try #require(results.values.first ?? nil)
            #expect(abs(returned.duration - 1.0) < 0.02)
            #expect(abs((try #require(RecordingFileInfo(contentsOf: sample.recording.url))).duration - 1.0) < 0.02)
            #expect(FileManager.default.fileExists(atPath: sample.recording.gifURL.path))
        }
    }

    @Test func aFailedGIFSaveInThePlayerKeepsTheSourceRecordingAndItsTrims() async throws {
        let sample = try await SampleRecording(format: .mp4)
        defer { sample.remove() }
        let notAFolder = sample.root.appending(path: "not-a-folder")
        try Data().write(to: notAFolder)
        var errors = 0
        let player = RecordingPlayerWindowController(
            recording: sample.recording,
            storage: sample.storage,
            saveDirectory: { notAFolder },
            showError: { _, _ in errors += 1 }
        )
        player.onClose = { _ in Issue.record("The player closed") }

        player.model.format = .gif
        player.trim(to: CMTimeRange(start: CMTime(value: 300, timescale: 600), end: CMTime(value: 600, timescale: 600)))
        player.saveDocument(nil)
        for _ in 0..<400 where errors == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(errors == 1)
        #expect(!player.model.isBusy)
        #expect(player.model.canUndo)
        #expect(FileManager.default.fileExists(atPath: sample.recording.url.path))
        #expect(!CaptureStorage.isPendingGIF(in: sample.recording.url.deletingLastPathComponent()))
        player.onClose = nil
        player.window.close()
    }

    @MainActor
    private final class PlayerResults {
        var values: [Recording?] = []

        func waitForOne() async throws {
            for _ in 0..<400 where values.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(values.count == 1)
        }
    }
}
