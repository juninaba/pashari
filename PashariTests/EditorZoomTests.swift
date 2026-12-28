import AppKit
import Carbon.HIToolbox
import Testing

@testable import Pashari

@MainActor
struct EditorZoomTests {
    private func open(width: Int = 3000, height: Int = 2000) throws -> (AnnotationEditorWindowController, NSScrollView) {
        let image = TestImages.make(width: width, height: height)
        let editor = AnnotationEditorWindowController(
            screenshot: Screenshot(image: image, scale: 1, capturedAt: Date())
        )
        editor.onClose = nil
        editor.zoomToFit()
        return (editor, try #require(editor.canvas.enclosingScrollView))
    }

    /// `keyboardType` 40 is a US keyboard and 42 a Japanese one. The layout
    /// is the one in use on the Mac that runs the test.
    private func key(
        _ keyCode: Int, _ flags: CGEventFlags = .maskCommand, keyboardType: Int64 = 40
    ) throws -> NSEvent {
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(keyCode), keyDown: true))
        event.setIntegerValueField(.keyboardEventKeyboardType, value: keyboardType)
        event.flags = flags
        return try #require(NSEvent(cgEvent: event))
    }

    private func scroll(
        _ delta: Int32, _ flags: CGEventFlags = .maskCommand, at point: CGPoint,
        in editor: AnnotationEditorWindowController, phase: Int64 = 0, momentum: Int64 = 0
    ) throws -> NSEvent {
        let event = try #require(CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0
        ))
        event.flags = flags
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        // An event made here has no window. Its place on screen then stands
        // for the place in the window.
        let place = position(of: point, in: editor)
        event.location = CGPoint(x: place.x, y: ScreenGeometry.primaryScreenHeight - place.y)
        return try #require(NSEvent(cgEvent: event))
    }

    private func position(of point: CGPoint, in editor: AnnotationEditorWindowController) -> CGPoint {
        editor.canvas.convert(point, to: nil)
    }

    @Test(arguments: [
        (40, kVK_ANSI_Equal, false), (40, kVK_ANSI_Equal, true), (40, kVK_ANSI_KeypadPlus, false),
        (42, kVK_ANSI_Semicolon, false), (42, kVK_ANSI_Semicolon, true),
    ])
    func commandPlusZoomsInOnUSAndJapaneseKeyboards(keyboardType: Int64, keyCode: Int, shift: Bool) throws {
        let (editor, scrollView) = try open()
        let before = scrollView.magnification
        let flags: CGEventFlags = shift ? [.maskCommand, .maskShift] : .maskCommand
        #expect(editor.window.performKeyEquivalent(with: try key(keyCode, flags, keyboardType: keyboardType)))
        #expect(scrollView.magnification > before)
    }

    @Test func theOtherKeysZoomOutAndBack() throws {
        let (editor, scrollView) = try open()
        let fitted = scrollView.magnification
        #expect(editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Minus)))
        #expect(scrollView.magnification < fitted)
        for _ in 0..<4 { _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Equal)) }
        #expect(scrollView.magnification > fitted)
        #expect(editor.window.performKeyEquivalent(with: try key(kVK_ANSI_0)))
        #expect(abs(scrollView.magnification - fitted) < 0.001)
        #expect(scrollView.documentVisibleRect.contains(editor.canvas.frame))
    }

    @Test func keysWithoutCommandOrWithOptionAreNotForZooming() throws {
        let (editor, scrollView) = try open()
        let before = scrollView.magnification
        for flags: CGEventFlags in [[], .maskShift, [.maskCommand, .maskAlternate], [.maskCommand, .maskControl]] {
            _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Equal, flags))
        }
        // On a US keyboard this key types ; and :.
        _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Semicolon))
        #expect(scrollView.magnification == before)
    }

    /// At 100% the picture is as sharp as it gets.
    @Test func theKeysStopAt100Percent() throws {
        let (editor, scrollView) = try open()
        var seen: [CGFloat] = []
        for _ in 0..<20 {
            _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Equal))
            seen.append(scrollView.magnification)
        }
        #expect(seen.contains(1))
        #expect(seen.last == 8)
        for _ in 0..<40 { _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Minus)) }
        #expect(abs(scrollView.magnification - 0.1) < 0.001)
    }

    @Test func theViewStaysOnTheSameSpot() throws {
        let (editor, scrollView) = try open()
        scrollView.setMagnification(1, centeredAt: CGPoint(x: 700, y: 500))
        let centre = CGPoint(x: scrollView.documentVisibleRect.midX, y: scrollView.documentVisibleRect.midY)
        _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Equal))
        #expect(abs(scrollView.documentVisibleRect.midX - centre.x) < 1)
        #expect(abs(scrollView.documentVisibleRect.midY - centre.y) < 1)
    }

    @Test func commandScrollingZoomsAroundThePointer() throws {
        let (editor, scrollView) = try open()
        let point = CGPoint(x: 1000, y: 700)
        scrollView.setMagnification(1, centeredAt: point)
        let place = position(of: point, in: editor)

        for delta: Int32 in [3, 5, -2] {
            let before = scrollView.magnification
            editor.window.sendEvent(try scroll(delta, at: point, in: editor))
            #expect((scrollView.magnification > before) == (delta > 0))
            let now = position(of: point, in: editor)
            #expect(hypot(now.x - place.x, now.y - place.y) < 1, "\(now) instead of \(place)")
        }
    }

    @Test func scrollingWithoutCommandDoesNotZoom() throws {
        let (editor, scrollView) = try open(width: 400, height: 8000)
        editor.window.sendEvent(try scroll(-5, [], at: CGPoint(x: 200, y: 100), in: editor))
        #expect(scrollView.magnification == 1)
    }

    /// A scroll that is still rolling when ⌘C is pressed must not zoom, and
    /// a zoom must not go on as a scroll.
    @Test func momentumBelongsToTheGestureThatStartedIt() throws {
        let (editor, scrollView) = try open()
        let point = CGPoint(x: 1000, y: 700)
        let began: Int64 = 1, changed: Int64 = 2, rolling: Int64 = 2
        let fitted = scrollView.magnification

        editor.window.sendEvent(try scroll(1, [], at: point, in: editor, phase: began))
        editor.window.sendEvent(try scroll(5, at: point, in: editor, momentum: rolling))
        #expect(scrollView.magnification == fitted)

        editor.window.sendEvent(try scroll(1, at: point, in: editor, phase: began))
        editor.window.sendEvent(try scroll(5, at: point, in: editor, phase: changed))
        let zoomed = scrollView.magnification
        let place = scrollView.documentVisibleRect
        #expect(zoomed > fitted)
        editor.window.sendEvent(try scroll(5, [], at: point, in: editor, momentum: rolling))
        #expect(scrollView.magnification == zoomed && scrollView.documentVisibleRect == place)
    }

    @Test func zoomingWorksWhileTypingAndKeepsTheTextInPlace() throws {
        let (editor, _) = try open(width: 600, height: 400)
        editor.model.tool = .text
        let click = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: position(of: CGPoint(x: 100, y: 80), in: editor), modifierFlags: [],
            timestamp: 0, windowNumber: editor.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: 1
        ))
        editor.canvas.mouseDown(with: click)
        let textView = try #require(editor.window.firstResponder as? NSTextView)
        textView.insertText("Hi", replacementRange: textView.selectedRange())

        #expect(editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Equal)))

        #expect(editor.window.firstResponder === textView)
        #expect(textView.string == "Hi")
        #expect(textView.frame.origin == CGPoint(x: 100, y: 80))
        editor.canvas.finishEditing()
        #expect(editor.model.document.annotations.map(\.shape) == [.text("Hi", origin: CGPoint(x: 100, y: 80))])
    }

    @Test func zoomingWorksWhileMatchesAreChosenAndWithACropFrame() throws {
        let (editor, scrollView) = try open()
        editor.model.redactionReview = RedactionReview(boxes: [CGRect(x: 10, y: 10, width: 20, height: 10)])
        var before = scrollView.magnification
        _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Equal))
        #expect(scrollView.magnification > before)
        #expect(editor.model.redactionReview?.selected == [0])
        editor.model.redactionReview = nil

        editor.model.tool = .crop
        editor.model.pendingCrop = CGRect(x: 100, y: 100, width: 500, height: 400)
        before = scrollView.magnification
        _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Equal))
        #expect(scrollView.magnification > before)
        #expect(editor.model.pendingCrop == CGRect(x: 100, y: 100, width: 500, height: 400))
    }

    /// With kana typing the keys give no Latin characters.
    @Test func theKeysHaveAFallbackForKanaTyping() {
        #expect(KeyLetter.onLatinLayout(keyCode: UInt16(kVK_ANSI_0)) == "0")
        #expect(KeyLetter.onLatinLayout(keyCode: UInt16(kVK_ANSI_KeypadPlus)) == "+")
    }
}
