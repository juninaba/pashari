import CoreGraphics
import Foundation

@testable import Pashari

nonisolated final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    override func object(forKey defaultName: String) -> Any? { values[defaultName] }
    override func string(forKey defaultName: String) -> String? { values[defaultName] as? String }
    override func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
}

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
