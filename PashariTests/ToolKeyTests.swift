import AppKit
import Carbon.HIToolbox
import Testing

@testable import Pashari

@MainActor
struct ToolKeyTests {
    private let keys: [(EditorTool, String, Int)] = [
        (.select, "v", kVK_ANSI_V), (.arrow, "a", kVK_ANSI_A), (.rectangle, "r", kVK_ANSI_R),
        (.ellipse, "o", kVK_ANSI_O), (.line, "l", kVK_ANSI_L), (.pen, "p", kVK_ANSI_P),
        (.text, "t", kVK_ANSI_T), (.counter, "n", kVK_ANSI_N), (.blur, "b", kVK_ANSI_B),
        (.redact, "x", kVK_ANSI_X), (.crop, "c", kVK_ANSI_C), (.eyedropper, "i", kVK_ANSI_I),
    ]

    @Test func everyToolHasAKeyOfItsOwn() {
        #expect(keys.map(\.0) == EditorTool.allCases)
        let harness = CanvasHarness()
        for (tool, letter, keyCode) in keys + keys.reversed() {
            harness.press(keyCode: keyCode, characters: letter)
            #expect(harness.model.tool == tool)
        }
        // Caps Lock gives capitals.
        harness.press(keyCode: kVK_ANSI_A, characters: "A", modifiers: .capsLock)
        #expect(harness.model.tool == .arrow)
    }

    @Test func theTooltipNamesTheKey() {
        for (tool, letter, _) in keys {
            #expect(tool.help == "\(tool.label) (\(letter.uppercased()))")
        }
    }

    /// The canvas takes no text, so an input method never sees its keys.
    /// With kana typing the keys still arrive as kana, and with a Russian
    /// layout as Cyrillic letters.
    @Test(arguments: ["ち", "ф"])
    func aKeyWorksWhateverItTypes(characters: String) throws {
        let harness = CanvasHarness()
        #expect(harness.canvas.inputContext == nil)
        harness.model.tool = .pen

        // Where the letter A is on the user's own Latin keyboard layout.
        let keyCode = try #require((0..<50).first { KeyLetter.onLatinLayout(keyCode: UInt16($0)) == "a" })
        harness.press(keyCode: keyCode, characters: characters)

        #expect(harness.model.tool == .arrow)
    }

    @Test(arguments: [NSEvent.ModifierFlags.command, .control, .option, .shift])
    func aLetterWithAModifierIsNotForTheTools(modifiers: NSEvent.ModifierFlags) {
        let harness = CanvasHarness()
        harness.model.tool = .pen

        harness.press(keyCode: kVK_ANSI_C, characters: "c", modifiers: modifiers)

        #expect(harness.model.tool == .pen)
    }

    @Test func typingATextTypesTheLetters() throws {
        let harness = CanvasHarness()
        harness.model.tool = .text
        harness.click(at: CGPoint(x: 20, y: 15))
        #expect(harness.window.firstResponder === harness.textView)

        harness.window.sendEvent(harness.key(kVK_ANSI_A, characters: "a"))

        #expect(harness.model.tool == .text)
        #expect(harness.textView != nil)
    }

    @Test func theKeysWaitWhileMatchesOrSubjectsAreChosen() {
        let harness = CanvasHarness()
        harness.model.tool = .redact
        harness.model.redactionReview = RedactionReview(boxes: [CGRect(x: 10, y: 10, width: 20, height: 10)])
        harness.press(keyCode: kVK_ANSI_A, characters: "a")
        #expect(harness.model.tool == .redact)
        #expect(harness.model.redactionReview != nil)
        harness.model.redactionReview = nil

        let subjects = FoundSubjects(outlines: [CGPath(rect: CGRect(x: 0, y: 0, width: 9, height: 9), transform: nil)]) {
            _ in await TestImages.make(width: 1, height: 1)
        }
        harness.model.subjectReview = SubjectReview(subjects: subjects, area: harness.model.visibleRect)
        harness.press(keyCode: kVK_ANSI_A, characters: "a")
        #expect(harness.model.tool == .redact)
        harness.model.subjectReview = nil

        harness.model.isExporting = true
        harness.press(keyCode: kVK_ANSI_A, characters: "a")
        #expect(harness.model.tool == .redact)
    }

    @Test func selectKeepsHoldOfTheMarkJustDrawnAndTheOthersLetGo() {
        let harness = CanvasHarness()
        harness.drag(from: CGPoint(x: 20, y: 30), to: CGPoint(x: 70, y: 30))

        harness.press(keyCode: kVK_ANSI_A, characters: "a")
        #expect(harness.model.selectedID != nil)
        harness.press(keyCode: kVK_ANSI_V, characters: "v")
        #expect(harness.model.selectedID != nil)
        harness.press(keyCode: kVK_ANSI_L, characters: "l")
        #expect(harness.model.selectedID == nil)
    }

    @Test func aMarkStillBeingDrawnIsKept() {
        let harness = CanvasHarness()
        harness.mouseDown(at: CGPoint(x: 20, y: 30))
        harness.mouseDragged(to: CGPoint(x: 70, y: 30))

        harness.press(keyCode: kVK_ANSI_P, characters: "p")
        harness.mouseDragged(to: CGPoint(x: 80, y: 40))
        harness.mouseUp(at: CGPoint(x: 80, y: 40))

        #expect(harness.shapes == [.arrow(from: CGPoint(x: 20, y: 30), to: CGPoint(x: 70, y: 30))])
        #expect(harness.model.tool == .pen)
    }
}
