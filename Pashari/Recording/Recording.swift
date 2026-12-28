import CoreGraphics
import Foundation

struct Recording {
    let url: URL
    let pointSize: CGSize
    let duration: TimeInterval
    let capturedAt: Date
    let format: RecordingFormat

    var gifURL: URL {
        RecordingFiles.gifURL(for: url)
    }
}
