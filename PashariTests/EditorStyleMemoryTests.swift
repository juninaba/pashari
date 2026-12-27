import Foundation
import Testing

@testable import Pashari

/// The colour and size chosen last are there in the next editor.
@MainActor
struct EditorStyleMemoryTests {
    private let defaults = MemoryDefaults()

    private func openEditor() -> EditorModel {
        EditorModel(screenshot: makeScreenshot(), defaults: defaults)
    }

    @Test func theFirstEditorStartsWithRedAndMedium() {
        let model = openEditor()

        #expect(model.color == .red)
        #expect(model.size == .medium)
    }

    @Test func theNextEditorStartsWithWhatWasChosenLast() {
        let first = openEditor()
        first.chooseColor(.green)
        first.chooseSize(.large)
        first.chooseColor(.blue)

        let next = openEditor()
        #expect(next.color == .blue)
        #expect(next.size == .large)
        #expect(next.displayedColor == .blue)
        #expect(next.displayedSize == .large)
        next.add(.counter(1, center: .zero))
        #expect(next.document.annotations.last?.color == .blue)
    }

    @Test func restylingAMarkIsRememberedToo() {
        let model = openEditor()
        model.add(.counter(1, center: CGPoint(x: 20, y: 20)))
        model.tool = .select
        model.select(at: CGPoint(x: 20, y: 20))

        model.chooseColor(.yellow)

        #expect(openEditor().color == .yellow)
    }

    /// The colours are greyed out then, so nothing was chosen.
    @Test func aChoiceThatDoesNotCountIsNotRemembered() {
        let model = openEditor()
        model.add(.redaction(CGRect(x: 10, y: 10, width: 30, height: 20)))
        model.tool = .select
        model.select(at: CGPoint(x: 20, y: 20))
        model.chooseColor(.green)
        model.deselect()
        model.isExporting = true
        model.chooseSize(.small)

        #expect(openEditor().color == .red)
        #expect(openEditor().size == .medium)
    }

    @Test func anUnknownValueFallsBack() {
        defaults.set("ultraviolet", forKey: "annotationColor")
        defaults.set("huge", forKey: "annotationSize")

        #expect(openEditor().color == .red)
        #expect(openEditor().size == .medium)
    }

    /// The tests run inside the real app, with the user's own settings.
    @Test func theOtherTestsLeaveTheUsersSettingsAlone() {
        func stored() -> [String?] {
            ["annotationColor", "annotationSize"].map { UserDefaults.standard.string(forKey: $0) }
        }
        let before = stored()

        for color in AnnotationColor.allCases { makeModel().chooseColor(color) }
        for size in StrokeSize.allCases { makeModel().chooseSize(size) }
        let editor = AnnotationEditorWindowController(screenshot: makeScreenshot())
        editor.model.chooseColor(before[0] == "green" ? .blue : .green)
        editor.model.chooseSize(before[1] == "large" ? .small : .large)

        #expect(stored() == before)
    }
}
