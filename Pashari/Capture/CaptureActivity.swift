import Foundation

enum CaptureActivity {
    case takingScreenshot
    case capturingScrollingArea
    case readingText
    case preparingToRecord
    case recording
    case showingDialog

    var title: String {
        switch self {
        case .takingScreenshot: String(localized: "Taking a screenshot…")
        case .capturingScrollingArea: String(localized: "Capturing a scrolling area…")
        case .readingText: String(localized: "Reading text…")
        case .preparingToRecord: String(localized: "Preparing to record…")
        case .recording: String(localized: "Recording…")
        case .showingDialog: String(localized: "A dialog is open")
        }
    }
}
