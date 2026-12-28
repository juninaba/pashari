import AppKit

final class AnnotationEditorController {
    var onFinish: ((Screenshot, CGDirectDisplayID?) -> Void)?
    var onPin: ((Screenshot) async throws -> Void)?

    private var editors: [AnnotationEditorWindowController] = []

    var hasOpenEditors: Bool { !editors.isEmpty }

    func open(_ screenshot: Screenshot, removingBackground: Bool = false, onClose: ((Screenshot?) -> Void)? = nil) {
        let editor = AnnotationEditorWindowController(
            model: EditorModel(screenshot: screenshot, defaults: .standard)
        )
        keep(editor, onClose: onClose)
        editor.show()
        if removingBackground { editor.removeBackground() }
    }

    func keep(_ editor: AnnotationEditorWindowController, onClose: ((Screenshot?) -> Void)? = nil) {
        editor.onPin = onPin
        editor.onClose = { [weak self, weak editor] result in
            if let onClose {
                onClose(result)
            } else if let result {
                self?.onFinish?(result, editor?.window.screen?.displayID)
            }
            DispatchQueue.main.async {
                self?.editors.removeAll { $0 === editor }
            }
        }
        editors.append(editor)
    }

    func showEditors() {
        for editor in editors where editor.window.delegate != nil {
            editor.window.makeKeyAndOrderFront(nil)
        }
    }
}
