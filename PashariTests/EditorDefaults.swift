import CoreGraphics
import Foundation

@testable import Pashari

/// Settings kept in memory, for one test only. A suite of its own would
/// leave a file behind in ~/Library/Preferences for every test run.
nonisolated final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    override func object(forKey defaultName: String) -> Any? { values[defaultName] }
    override func string(forKey defaultName: String) -> String? { values[defaultName] as? String }
    override func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
}

// The tests run inside the real Pashari.app, so `UserDefaults.standard` holds
// the user's own settings. The app has to name the settings an editor uses.
// Only the tests may leave them out, and get empty ones of their own.

extension EditorModel {
    convenience init(
        screenshot: Screenshot,
        renderBlur: @escaping @MainActor (Screenshot) -> CGImage? = AnnotationRenderer.blurredImage(of:)
    ) {
        self.init(screenshot: screenshot, renderBlur: renderBlur, defaults: MemoryDefaults())
    }
}

extension AnnotationEditorWindowController {
    convenience init(screenshot: Screenshot) {
        self.init(model: EditorModel(screenshot: screenshot))
    }
}
