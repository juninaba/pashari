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
        _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Semicolon))
        #expect(scrollView.magnification == before)
    }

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

    private func crop(_ editor: AnnotationEditorWindowController, to rect: CGRect) {
        editor.model.tool = .crop
        editor.model.pendingCrop = rect
        editor.canvas.finishEditing()
    }

    @Test func aSmallCropIsShownLargerAndUndoShowsTheWholePictureAgain() throws {
        let (editor, scrollView) = try open()
        let fitted = scrollView.magnification
        #expect(fitted < 1)

        crop(editor, to: CGRect(x: 1000, y: 800, width: 300, height: 200))
        #expect(scrollView.magnification == 1)
        #expect(scrollView.documentVisibleRect.contains(editor.canvas.frame))

        editor.canvas.undo(nil)
        #expect(abs(scrollView.magnification - fitted) < 0.001)
        editor.canvas.redo(nil)
        #expect(scrollView.magnification == 1)
    }

    @Test func aCropKeepsTheUsersZoomAsFarAsItFits() throws {
        let (editor, scrollView) = try open()
        scrollView.setMagnification(1.5, centeredAt: CGPoint(x: 1100, y: 900))
        crop(editor, to: CGRect(x: 1000, y: 800, width: 100, height: 80))
        #expect(scrollView.magnification == 1.5)
        #expect(scrollView.documentVisibleRect.contains(editor.canvas.frame))

        let (second, scrollView2) = try open()
        scrollView2.setMagnification(8, centeredAt: CGPoint(x: 1100, y: 900))
        crop(second, to: CGRect(x: 1000, y: 800, width: 300, height: 200))
        #expect(scrollView2.magnification > 1 && scrollView2.magnification < 8)
        #expect(scrollView2.documentVisibleRect.contains(second.canvas.frame))
    }

    @Test func aCropAfterZoomingOutIsNotLeftTiny() throws {
        let (editor, scrollView) = try open()
        scrollView.magnification = 0.12
        crop(editor, to: CGRect(x: 1000, y: 800, width: 300, height: 200))
        #expect(scrollView.magnification == 1)
    }

    @Test func undoingACropLeavesTheUsersZoomAndPlace() throws {
        let (editor, scrollView) = try open()
        crop(editor, to: CGRect(x: 1500, y: 1200, width: 300, height: 200))
        scrollView.magnification = 2
        let shown = editor.canvas.visibleRect.offsetBy(dx: 1500, dy: 1200)

        editor.canvas.undo(nil)

        #expect(scrollView.magnification == 2)
        #expect(editor.canvas.visibleRect.intersection(shown).width > shown.width - 2)
        #expect(editor.canvas.visibleRect.intersection(shown).height > shown.height - 2)
    }

    @Test func aZoomChosenByKeyIsKeptAlsoWhenItIsTheFittedOne() throws {
        let (editor, scrollView) = try open()
        crop(editor, to: CGRect(x: 1500, y: 1200, width: 300, height: 200))
        _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Equal))
        _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_Minus))
        #expect(scrollView.magnification == 1)
        editor.canvas.undo(nil)
        #expect(scrollView.magnification == 1)
    }

    @Test func momentumAfterFittingDoesNotCountAsTheUsersZoom() throws {
        let (editor, scrollView) = try open()
        let fitted = scrollView.magnification
        crop(editor, to: CGRect(x: 1500, y: 1200, width: 300, height: 200))
        let point = CGPoint(x: 150, y: 100)
        editor.window.sendEvent(try scroll(5, at: point, in: editor, phase: 1))
        #expect(scrollView.magnification > 1)
        _ = editor.window.performKeyEquivalent(with: try key(kVK_ANSI_0))
        editor.window.sendEvent(try scroll(5, at: point, in: editor, momentum: 2))
        #expect(scrollView.magnification == 1)
        editor.canvas.undo(nil)
        #expect(scrollView.magnification == fitted)
    }

    @Test func nothingElseChangesTheZoom() throws {
        let (editor, scrollView) = try open()
        scrollView.setMagnification(2, centeredAt: CGPoint(x: 1100, y: 900))
        let shown = scrollView.documentVisibleRect

        editor.model.add(.rectangle(CGRect(x: 10, y: 10, width: 50, height: 50)))
        editor.canvas.undo(nil)
        editor.canvas.redo(nil)
        editor.model.tool = .crop
        editor.model.pendingCrop = CGRect(x: 1000, y: 800, width: 300, height: 200)
        editor.canvas.undo(nil)

        #expect(scrollView.magnification == 2 && scrollView.documentVisibleRect == shown)
    }

    @Test func aTallCropIsFittedToTheWidthAndShownFromItsTop() throws {
        let (editor, scrollView) = try open(width: 400, height: 8000)
        editor.canvas.scroll(CGPoint(x: 0, y: 5000))
        crop(editor, to: CGRect(x: 0, y: 1000, width: 390, height: 6000))
        #expect(scrollView.magnification == 1)
        #expect(scrollView.documentVisibleRect.minY == 0)

        crop(editor, to: CGRect(x: 0, y: 5000, width: 390, height: 200))
        editor.canvas.undo(nil)
        #expect(editor.canvas.visibleRect.contains(CGRect(x: 0, y: 4000, width: 390, height: 200)))
    }

    @Test func theKeysHaveAFallbackForKanaTyping() {
        #expect(KeyLetter.onLatinLayout(keyCode: UInt16(kVK_ANSI_0)) == "0")
        #expect(KeyLetter.onLatinLayout(keyCode: UInt16(kVK_ANSI_KeypadPlus)) == "+")
    }
}
