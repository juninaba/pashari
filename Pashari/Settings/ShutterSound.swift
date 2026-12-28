import AppKit

enum ShutterSound: String, CaseIterable, Identifiable {
    case off
    case filmCamera

    var id: Self { self }

    var label: String {
        switch self {
        case .off: String(localized: "None")
        case .filmCamera: String(localized: "Film camera")
        }
    }

    var fileURL: URL? {
        let name: String? = switch self {
        case .off: nil
        case .filmCamera: "film-camera"
        }
        return name.flatMap { Bundle.main.url(forResource: $0, withExtension: "wav") }
    }

    func play() {
        guard let url = fileURL, let sound = NSSound(contentsOf: url, byReference: true) else { return }
        Self.playing.removeAll { !$0.isPlaying }
        Self.playing.append(sound)
        sound.play()
    }

    private static var playing: [NSSound] = []
}
