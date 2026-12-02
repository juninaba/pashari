import Foundation

/// Output format for screen recordings: an H.264 MP4 video or an animated GIF.
nonisolated enum RecordingFormat: String, CaseIterable, Identifiable, Equatable, Sendable {
    case mp4
    case gif

    var id: Self { self }

    var pathExtension: String { rawValue }

    var label: String {
        switch self {
        case .mp4: "MP4"
        case .gif: "GIF"
        }
    }

    var supportsAudio: Bool {
        self == .mp4
    }
}
