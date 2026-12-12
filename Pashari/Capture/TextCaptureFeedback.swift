import AppKit

enum TextCaptureFeedback {
    case copied
    case noText
    case captureFailed
    case recognitionFailed
    case copyFailed

    static let duration: Duration = .seconds(2)

    private var message: String {
        switch self {
        case .copied: String(localized: "Text copied")
        case .noText: String(localized: "No text found")
        case .captureFailed: String(localized: "Could not capture the screen")
        case .recognitionFailed: String(localized: "Could not recognize text")
        case .copyFailed: String(localized: "Could not copy text")
        }
    }

    func show() {
        CaptureFeedbackView(message: message).show(on: NSScreen.underMouse ?? NSScreen.main, for: Self.duration)
    }
}
