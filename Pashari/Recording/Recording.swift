import CoreGraphics
import Foundation

/// A finished recording of an area or a window of the screen: an MP4 file in a
/// working folder of its own (see `CaptureStorage`), as a screenshot has its PNG.
/// When `format` is `.gif`, the MP4 stays as the editable source for playback
/// and trimming while the delivered output is a companion GIF beside it.
struct Recording {
    let url: URL
    /// The size of the recorded area or window, in points.
    let pointSize: CGSize
    let duration: TimeInterval
    /// When recording began.
    let capturedAt: Date
    let format: RecordingFormat

    init(
        url: URL,
        pointSize: CGSize,
        duration: TimeInterval,
        capturedAt: Date,
        format: RecordingFormat = .mp4
    ) {
        self.url = url
        self.pointSize = pointSize
        self.duration = duration
        self.capturedAt = capturedAt
        self.format = format
    }

    var gifURL: URL {
        RecordingFiles.gifURL(for: url)
    }
}
