import CoreMedia
import ScreenCaptureKit

nonisolated final class ScrollRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Progress: Equatable, Sendable {
        var pictureHeight: Int
        var isLost = false
        var isFull = false
        var preview: CGImage?
        var overview: ScrollOverview?

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.pictureHeight == rhs.pictureHeight
                && lhs.isLost == rhs.isLost
                && lhs.isFull == rhs.isFull
                && lhs.preview === rhs.preview
                && lhs.overview == rhs.overview
        }
    }

    struct ProgressTracker {
        private(set) var progress = Progress(pictureHeight: 0)
        private let previewTailRows: Int
        private var overviewMaker: ScrollOverviewMaker?
        private var lastPreviewContentHeight = 0
        private var lastFrameOverlappedTail = false

        init(previewTailRows: Int, overviewMaker: ScrollOverviewMaker? = nil) {
            self.previewTailRows = previewTailRows
            self.overviewMaker = overviewMaker
        }

        mutating func update(
            after outcome: ScrollStitcher.Outcome,
            stitcher: ScrollStitcher,
            colorSpace: CGColorSpace
        ) -> Progress? {
            var newProgress = progress
            newProgress.pictureHeight = stitcher.pictureHeight
            newProgress.isFull = outcome == .full
            switch outcome {
            case .lost:
                newProgress.isLost = true
            case .ignored:
                break
            case .started, .unchanged, .scrolled, .changedInPlace, .full:
                newProgress.isLost = false
            }

            if previewTailRows > 0 {
                switch outcome {
                case .lost, .ignored, .unchanged:
                    break
                case .full where progress.isFull:
                    break
                case .started, .scrolled, .full:
                    let height = stitcher.stitchedContentHeight
                    let heightChanged = height != lastPreviewContentHeight
                    lastPreviewContentHeight = height
                    let overlapsTail = stitcher.lastFrameOverlapsTail(maximumRows: previewTailRows)
                    if heightChanged
                        || overlapsTail
                        || lastFrameOverlappedTail
                        || stitcher.lastBackfillOverlapsTail(maximumRows: previewTailRows) {
                        if let preview = stitcher.makeTailImage(maximumRows: previewTailRows, colorSpace: colorSpace) {
                            newProgress.preview = preview
                        }
                    }
                    lastFrameOverlappedTail = overlapsTail
                case .changedInPlace:
                    let overlapsTail = stitcher.lastFrameOverlapsTail(maximumRows: previewTailRows)
                    if stitcher.lastChangeOverlapsTail(maximumRows: previewTailRows) {
                        if let preview = stitcher.makeTailImage(maximumRows: previewTailRows, colorSpace: colorSpace) {
                            newProgress.preview = preview
                        }
                    }
                    lastFrameOverlappedTail = overlapsTail
                }
            }

            switch outcome {
            case .lost, .ignored:
                break
            case .full where progress.isFull:
                break
            case .started, .unchanged, .scrolled, .changedInPlace, .full:
                newProgress.overview = overviewMaker?.update(from: stitcher, colorSpace: colorSpace)
            }

            guard newProgress != progress else { return nil }
            progress = newProgress
            return newProgress
        }
    }

    private static let scrollBarWidth: CGFloat = 16

    static func maximumHeight(forWidth width: Int) -> Int {
        min(30_000, 60_000_000 / max(width, 1))
    }

    static func previewRows(
        forAreaWidth areaWidth: CGFloat,
        scale: CGFloat,
        previewSize: CGSize
    ) -> Int {
        guard areaWidth > 0, scale > 0, previewSize.width > 0, previewSize.height > 0 else {
            return 0
        }
        let fitScale = min(1, previewSize.width / areaWidth)
        let sourceHeight = min(previewSize.height / fitScale, previewSize.height * 3)
        return Int((sourceHeight * scale).rounded(.up))
    }

    let scale: CGFloat

    private let queue = DispatchQueue(label: "io.github.juninaba.pashari.scroll-recorder", qos: .userInteractive)
    private var stream: SCStream?
    private let fallbackColorSpace: CGColorSpace
    private let onProgress: @Sendable (Progress) -> Void
    private let onFailure: @Sendable (Error) -> Void

    private var stitcher: ScrollStitcher
    private var colorSpace: CGColorSpace?
    private var progressTracker: ProgressTracker

    init(
        area: CGRect,
        of display: SCDisplay,
        filter: SCContentFilter,
        previewSize: CGSize,
        overviewSize: CGSize = .zero,
        onProgress: @escaping @Sendable (Progress) -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) {
        scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = area
        configuration.width = Int((area.width * scale).rounded())
        configuration.height = Int((area.height * scale).rounded())
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.captureResolution = .best
        configuration.showsCursor = false
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.queueDepth = 5

        stitcher = ScrollStitcher(
            width: configuration.width,
            height: configuration.height,
            maximumHeight: Self.maximumHeight(forWidth: configuration.width),
            ignoringRightColumns: Int((Self.scrollBarWidth * scale).rounded())
        )
        let previewTailRows = Self.previewRows(forAreaWidth: area.width, scale: scale, previewSize: previewSize)
        let overviewMaker = overviewSize == .zero ? nil : ScrollOverviewMaker(
            pictureWidth: configuration.width,
            maximumSize: CGSize(width: overviewSize.width * scale, height: overviewSize.height * scale)
        )
        progressTracker = ProgressTracker(previewTailRows: previewTailRows, overviewMaker: overviewMaker)
        fallbackColorSpace = CGDisplayCopyColorSpace(display.displayID)
        self.onProgress = onProgress
        self.onFailure = onFailure
        super.init()
        stream = SCStream(filter: filter, configuration: configuration, delegate: self)
    }

    func start() async throws {
        guard let stream else { return }
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try await stream.startCapture()
        } catch {
            self.stream = nil
            throw error
        }
    }

    func cancel() async {
        try? await stream?.stopCapture()
        stream = nil
    }

    func stop() async -> CGImage? {
        try? await stream?.stopCapture()
        stream = nil
        return await withCheckedContinuation { continuation in
            queue.async {
                let colorSpace = self.colorSpace ?? self.fallbackColorSpace
                continuation.resume(returning: self.stitcher.makeImage(colorSpace: colorSpace))
            }
        }
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard
            type == .screen,
            sampleBuffer.hasNewScreenFrame,
            let pixelBuffer = sampleBuffer.imageBuffer,
            CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
            CVPixelBufferGetWidth(pixelBuffer) == stitcher.width,
            CVPixelBufferGetHeight(pixelBuffer) == stitcher.height
        else { return }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let pixels = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }

        if colorSpace == nil {
            colorSpace = Self.colorSpace(of: pixelBuffer)
        }
        let outcome = stitcher.add(
            ScrollStitcher.Frame(
                width: stitcher.width,
                height: stitcher.height,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                pixels: UnsafeRawPointer(pixels)
            )
        )
        report(outcome)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.capture.error("Scroll recording stopped: \(error.logCode, privacy: .public)")
        onFailure(error)
    }

    private func report(_ outcome: ScrollStitcher.Outcome) {
        let wasLost = progressTracker.progress.isLost
        guard let newProgress = progressTracker.update(
            after: outcome,
            stitcher: stitcher,
            colorSpace: colorSpace ?? fallbackColorSpace
        ) else { return }
        if newProgress.isLost != wasLost {
            let change = newProgress.isLost ? "lost track of" : "found"
            Log.capture.info("Scroll recording \(change, privacy: .public) the content")
        }
        onProgress(newProgress)
    }

    private static func colorSpace(of pixelBuffer: CVPixelBuffer) -> CGColorSpace? {
        if let colorSpace = CVImageBufferGetColorSpace(pixelBuffer)?.takeUnretainedValue() {
            return colorSpace
        }
        guard let attachments = CVBufferCopyAttachments(pixelBuffer, .shouldPropagate) else { return nil }
        return CVImageBufferCreateColorSpaceFromAttachments(attachments)?.takeRetainedValue()
    }
}
