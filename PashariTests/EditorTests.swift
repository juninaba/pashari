import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing

@testable import Pashari

@MainActor
struct MainMenuTests {
    @Test func hasTheStandardShortcuts() {
        let items = MainMenu.make().items.compactMap(\.submenu).flatMap(\.items)
        func action(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> Selector? {
            items.first { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == modifiers }?.action
        }

        #expect(action("w") == #selector(NSWindow.performClose(_:)))
        #expect(action("s") == #selector(NSDocument.save(_:)))
        #expect(action("z") == #selector(AnnotationCanvasView.undo(_:)))
        #expect(action("z", [.command, .shift]) == #selector(AnnotationCanvasView.redo(_:)))
        #expect(action("x") == #selector(NSText.cut(_:)))
        #expect(action("c") == #selector(NSText.copy(_:)))
        #expect(action("v") == #selector(NSText.paste(_:)))
        #expect(action("a") == #selector(NSText.selectAll(_:)))
        #expect(action("q") == nil)
    }
}

@MainActor
struct EditorShortcutTests {
    @Test func theEditorHandlesTheShortcuts() {
        let editor = AnnotationEditorWindowController(screenshot: makeScreenshot())
        editor.onClose = nil
        editor.window.makeFirstResponder(editor.canvas)

        #expect(receiver(of: #selector(AnnotationCanvasView.undo(_:)), in: editor.window) === editor.canvas)
        #expect(receiver(of: #selector(AnnotationCanvasView.redo(_:)), in: editor.window) === editor.canvas)
        #expect(receiver(of: #selector(NSText.copy(_:)), in: editor.window) === editor)
        #expect(receiver(of: #selector(NSDocument.save(_:)), in: editor.window) === editor)
        #expect(receiver(of: #selector(NSWindow.performClose(_:)), in: editor.window) === editor.window)
    }

    @Test func whileTypingCopyIsForTheTextAndSaveStillWorks() throws {
        let editor = AnnotationEditorWindowController(screenshot: makeScreenshot())
        editor.onClose = nil
        editor.model.tool = .text
        let click = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: editor.canvas.convert(CGPoint(x: 20, y: 15), to: nil),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: editor.window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        )
        editor.canvas.mouseDown(with: click)

        #expect(editor.window.firstResponder is NSTextView)
        #expect(receiver(of: #selector(NSText.copy(_:)), in: editor.window) is NSTextView)
        #expect(receiver(of: #selector(NSDocument.save(_:)), in: editor.window) === editor)
        #expect(receiver(of: #selector(NSWindow.performClose(_:)), in: editor.window) === editor.window)
        #expect(receiver(of: #selector(AnnotationCanvasView.undo(_:)), in: editor.window) === editor.canvas)
    }

    @Test func cancellingTheChoiceOfAFolderKeepsTheEditorToSaveAgain() async throws {
        let destination = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: destination) }
        var chosen: URL?
        let editor = AnnotationEditorWindowController(
            model: EditorModel(screenshot: makeScreenshot()),
            showError: { error, _ in Issue.record(error) },
            saveDirectory: { chosen }
        )
        var closed = 0
        editor.onClose = { result in
            #expect(result == nil)
            closed += 1
        }
        editor.model.add(.counter(1, center: CGPoint(x: 20, y: 20)))

        editor.saveDocument(nil)
        #expect(closed == 0)
        #expect(editor.model.canEdit)
        #expect(editor.model.document.annotations.count == 1)

        chosen = destination
        editor.saveDocument(nil)
        for _ in 0..<200 where closed == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(closed == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).count == 1)
    }

    @Test func undoOutsideTypingStepsThroughThePicture() {
        let harness = CanvasHarness()
        harness.model.add(.counter(1, center: CGPoint(x: 20, y: 20)))

        harness.canvas.undo(nil)
        #expect(harness.shapes.isEmpty)
        harness.canvas.redo(nil)
        #expect(harness.shapes == [.counter(1, center: CGPoint(x: 20, y: 20))])
    }

    @Test func undoWhileTypingTakesBackTheTyping() {
        let harness = CanvasHarness()
        harness.model.add(.counter(1, center: CGPoint(x: 80, y: 40)))
        harness.model.tool = .text
        harness.click(at: CGPoint(x: 20, y: 15))
        harness.type("Hello")

        harness.canvas.undo(nil)

        #expect(harness.textView?.string == "")
        #expect(harness.shapes == [.counter(1, center: CGPoint(x: 80, y: 40))])
    }

    @Test func theToolbarUndoesTheTypingLikeCommandZ() throws {
        let editor = AnnotationEditorWindowController(screenshot: makeScreenshot())
        editor.onClose = nil
        editor.model.crop(to: CGRect(x: 10, y: 10, width: 60, height: 40))
        editor.model.tool = .text
        let click = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: editor.canvas.convert(CGPoint(x: 20, y: 15), to: nil),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: editor.window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        )
        editor.canvas.mouseDown(with: click)
        let textView = try #require(editor.window.firstResponder as? NSTextView)
        textView.insertText("Hi", replacementRange: textView.selectedRange())
        let toolbar = try #require(
            editor.window.contentView?.subviews.compactMap { $0 as? NSHostingView<EditorToolbarView> }.first
        )

        toolbar.rootView.onUndo()

        #expect(textView.string == "")
        #expect(editor.model.document.cropRect != nil)
    }

    private func receiver(of action: Selector, in window: NSWindow) -> AnyObject? {
        var responder: NSResponder? = window.firstResponder
        while let current = responder {
            if current.responds(to: action) { return current }
            responder = current.nextResponder
        }
        guard let delegate = window.delegate, delegate.responds(to: action) else { return nil }
        return delegate
    }
}

@MainActor
struct EditorToolTests {
    private let start = CGPoint(x: 50, y: 40)
    private let end = CGPoint(x: 10, y: 100)

    @Test func lineToolsKeepTheDragDirection() {
        #expect(EditorTool.arrow.shape(from: start, to: end) == .arrow(from: start, to: end))
        #expect(EditorTool.line.shape(from: start, to: end) == .line(from: start, to: end))
    }

    @Test func boxToolsNormaliseTheDragIntoARectangle() {
        let rect = CGRect(x: 10, y: 40, width: 40, height: 60)

        #expect(EditorTool.rectangle.shape(from: start, to: end) == .rectangle(rect))
        #expect(EditorTool.ellipse.shape(from: start, to: end) == .ellipse(rect))
        #expect(EditorTool.blur.shape(from: start, to: end) == .blur(rect))
        #expect(EditorTool.redact.shape(from: start, to: end) == .redaction(rect))
    }

    @Test func otherToolsDoNotMakeAShapeFromADrag() {
        for tool in [EditorTool.select, .pen, .text, .counter, .crop, .eyedropper] {
            #expect(tool.shape(from: start, to: end) == nil)
        }
    }

    @Test func everyToolHasAnExistingSymbolAndALabel() {
        for tool in EditorTool.allCases {
            #expect(NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: nil) != nil)
            #expect(!tool.label.isEmpty)
        }
    }
}

@MainActor
struct EditorModelTests {
    @Test func addedMarksUseTheSelectedColourAndSize() {
        let model = makeModel()
        model.color = .blue
        model.size = .large

        model.add(.rectangle(CGRect(x: 1, y: 2, width: 30, height: 40)))

        let annotation = model.document.annotations.last
        #expect(annotation?.color == .blue)
        #expect(annotation?.size == .large)
        #expect(annotation?.shape == .rectangle(CGRect(x: 1, y: 2, width: 30, height: 40)))
    }

    @Test func undoAndRedoStepThroughChanges() {
        let model = makeModel()
        #expect(!model.canUndo)

        model.add(.counter(1, center: CGPoint(x: 5, y: 5)))
        model.add(.counter(2, center: CGPoint(x: 9, y: 9)))
        model.undo()

        #expect(model.document.annotations.count == 1)
        #expect(model.canUndo)
        #expect(model.canRedo)

        model.redo()
        #expect(model.document.annotations.count == 2)
    }

    @Test func cropIsClippedToTheImageAndCanBeUndone() {
        let model = makeModel()

        model.crop(to: CGRect(x: 50, y: 20, width: 500, height: 500))

        #expect(model.visibleRect == CGRect(x: 50, y: 20, width: 50, height: 40))
        model.undo()
        #expect(model.visibleRect == CGRect(x: 0, y: 0, width: 100, height: 60))
    }

    @Test func cropEdgesLandOnWholePixels() {
        let model = makeModel()

        model.crop(to: CGRect(x: 10.3, y: 5.2, width: 40.4, height: 20.1))

        #expect(model.visibleRect == CGRect(x: 10.5, y: 5, width: 40, height: 20.5))
    }

    @Test func aSecondCropStaysInsideTheFirst() {
        let model = makeModel()
        model.crop(to: CGRect(x: 20, y: 10, width: 60, height: 40))

        model.crop(to: CGRect(x: 0, y: 0, width: 50, height: 30))

        #expect(model.visibleRect == CGRect(x: 20, y: 10, width: 30, height: 20))
    }

    @Test func changesAreAnnounced() {
        let model = makeModel()
        var documentChanges = 0
        var toolChanges = 0
        model.onDocumentChange = { documentChanges += 1 }
        model.onToolChange = { toolChanges += 1 }

        model.add(.counter(1, center: .zero))
        model.undo()
        model.tool = .pen

        #expect(documentChanges == 2)
        #expect(toolChanges == 1)
    }

    @Test func blurPatchesAreOnlyForBlurMarks() {
        let model = makeModel()
        let arrow = Annotation(
            shape: .arrow(from: .zero, to: CGPoint(x: 30, y: 20)),
            color: .red,
            size: .medium
        )
        let blur = Annotation(
            shape: .blur(CGRect(x: 10, y: 10, width: 30, height: 20)),
            color: .red,
            size: .medium
        )

        #expect(model.blurPatches(for: [arrow]).isEmpty)
        #expect(model.blurPatches(for: [arrow, blur]).count == 1)
    }

    @Test func resizingOneBlurRendersOnlyThatOneAnew() {
        var rendered: [CGRect] = []
        let model = EditorModel(
            screenshot: Screenshot(image: TestImages.make(width: 200, height: 120), scale: 2, capturedAt: Date())
        ) { rect, screenshot in
            rendered.append(rect)
            return BlurPatch.render(rect, of: screenshot)
        }
        let still = Annotation(shape: .blur(CGRect(x: 0, y: 0, width: 20, height: 20)), color: .red, size: .medium)
        var resized = Annotation(shape: .blur(CGRect(x: 60, y: 0, width: 20, height: 20)), color: .red, size: .medium)
        #expect(model.blurPatches(for: [still, resized]).count == 2)

        resized.shape = .blur(CGRect(x: 60, y: 0, width: 20, height: 40))
        #expect(model.blurPatches(for: [still, resized]).count == 2)

        #expect(rendered.map(\.height) == [20, 20, 40])
    }

    @Test func nothingChangesWhileExporting() {
        let model = makeModel()
        model.add(.counter(1, center: CGPoint(x: 20, y: 20)))
        let before = model.document

        model.isExporting = true
        model.add(.counter(2, center: CGPoint(x: 40, y: 20)))
        model.crop(to: CGRect(x: 10, y: 10, width: 40, height: 30))
        model.undo()

        #expect(model.document == before)
        model.isExporting = false
        model.undo()
        #expect(model.document.annotations.isEmpty)
    }

    @Test func flattenedIsTheOriginalWhenNothingChanged() throws {
        let model = makeModel()

        #expect(try model.flattened().image === model.screenshot.image)
    }

    @Test func flattenedHasTheCroppedSize() throws {
        let model = makeModel()
        model.crop(to: CGRect(x: 10, y: 10, width: 40, height: 20))

        let result = try model.flattened()

        #expect(result.image.width == 80)
        #expect(result.image.height == 40)
    }
}

@MainActor
struct AnnotationCanvasViewTests {
    @Test func draggingWithTheArrowToolAddsAnArrow() {
        let harness = CanvasHarness()
        harness.model.tool = .arrow

        harness.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 60, y: 40))

        #expect(harness.shapes == [.arrow(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 60, y: 40))])
    }

    @Test func draggingWithTheRedactToolAddsARedaction() {
        let harness = CanvasHarness()
        harness.model.tool = .redact

        harness.drag(from: CGPoint(x: 60, y: 40), to: CGPoint(x: 10, y: 20))

        #expect(harness.shapes == [.redaction(CGRect(x: 10, y: 20, width: 50, height: 20))])
    }

    @Test(arguments: [false, true])
    func changingTheBackgroundMidDragKeepsTheRedactionInPlace(redo: Bool) throws {
        let harness = CanvasHarness()
        harness.model.crop(to: CGRect(x: 50, y: 20, width: 50, height: 40))
        harness.model.applyCutout(TestImages.make(width: 100, height: 80))
        if redo { harness.canvas.undo(nil) }
        harness.model.tool = .redact
        harness.mouseDown(at: CGPoint(x: 8, y: 8))
        harness.mouseDragged(to: CGPoint(x: 30, y: 26))

        if redo { harness.canvas.redo(nil) } else { harness.canvas.undo(nil) }

        let black = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 255)
        #expect(harness.renderedPixel(at: CGPoint(x: 16, y: 16)).isSeeThroughBlue)
        harness.mouseDragged(to: CGPoint(x: 36, y: 30))
        harness.mouseUp(at: CGPoint(x: 36, y: 30))
        let output = try harness.model.flattened()
        #expect(output.isCutout == redo)
        #expect(TestImages.pixel(of: output.image, x: 32, y: 32) == black)
        #expect(TestImages.pixel(of: output.image, x: 66, y: 56) == black)
    }

    @Test func aBoxIsShownWhileDraggingOnlyOnceItIsBigEnoughToKeep() {
        let harness = CanvasHarness()
        harness.model.tool = .redact

        harness.mouseDown(at: CGPoint(x: 10, y: 20))
        harness.mouseDragged(to: CGPoint(x: 60, y: 22))
        #expect(harness.renderedPixel(at: CGPoint(x: 35, y: 21)) == .blue)

        harness.mouseDragged(to: CGPoint(x: 60, y: 30))
        #expect(harness.renderedPixel(at: CGPoint(x: 35, y: 25)).isSeeThroughBlue)
        harness.canvas.finishEditing()
        #expect(harness.shapes == [.redaction(CGRect(x: 10, y: 20, width: 50, height: 10))])
    }

    @Test func copyingWhileAMarkIsStillBeingMovedKeepsItWhereItIsShown() {
        let harness = CanvasHarness()
        harness.model.add(.redaction(CGRect(x: 10, y: 10, width: 30, height: 20)))
        harness.model.tool = .select

        harness.mouseDown(at: CGPoint(x: 20, y: 20))
        harness.mouseDragged(to: CGPoint(x: 40, y: 30))
        harness.canvas.finishEditing()
        #expect(harness.shapes == [.redaction(CGRect(x: 30, y: 20, width: 30, height: 20))])

        harness.mouseUp(at: CGPoint(x: 40, y: 30))
        #expect(harness.shapes == [.redaction(CGRect(x: 30, y: 20, width: 30, height: 20))])
    }

    @Test func aBoxResizedPastItsSmallestSizeIsKeptAsShown() {
        let harness = CanvasHarness()
        harness.model.add(.redaction(CGRect(x: 20, y: 10, width: 40, height: 20)))
        harness.model.tool = .select
        harness.model.select(at: CGPoint(x: 40, y: 20))

        harness.mouseDown(at: CGPoint(x: 60, y: 30))
        harness.mouseDragged(to: CGPoint(x: 18, y: 55))
        #expect(harness.renderedPixel(at: CGPoint(x: 21, y: 45)).isSeeThroughBlue)
        harness.canvas.finishEditing()
        #expect(harness.shapes == [.redaction(CGRect(x: 20, y: 10, width: 3, height: 45))])
    }

    @Test func aResizeTooSmallToKeepShowsTheMarkAsItWas() {
        let harness = CanvasHarness()
        harness.model.add(.arrow(from: CGPoint(x: 10, y: 30), to: CGPoint(x: 60, y: 30)))
        harness.model.tool = .select
        harness.model.select(at: CGPoint(x: 35, y: 30))

        harness.mouseDown(at: CGPoint(x: 60, y: 30))
        harness.mouseDragged(to: CGPoint(x: 11, y: 30))
        #expect(harness.renderedPixel(at: CGPoint(x: 35, y: 30)) != .blue)
        harness.canvas.finishEditing()
        #expect(harness.shapes == [.arrow(from: CGPoint(x: 10, y: 30), to: CGPoint(x: 60, y: 30))])
    }

    @Test func aBarelyMovedDragAddsNothing() {
        let harness = CanvasHarness()
        harness.model.tool = .rectangle

        harness.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 11, y: 11))

        #expect(harness.shapes.isEmpty)
        #expect(!harness.model.canUndo)
    }

    @Test func thePenCollectsEveryPointOfTheStroke() {
        let harness = CanvasHarness()
        harness.model.tool = .pen
        let points = [CGPoint(x: 5, y: 5), CGPoint(x: 10, y: 8), CGPoint(x: 20, y: 6)]

        harness.stroke(through: points)

        #expect(harness.shapes == [.pen(points)])
    }

    @Test func clickingWithTheNumberToolCountsUp() {
        let harness = CanvasHarness()
        harness.model.tool = .counter

        harness.click(at: CGPoint(x: 10, y: 10))
        harness.click(at: CGPoint(x: 30, y: 10))

        #expect(harness.shapes == [
            .counter(1, center: CGPoint(x: 10, y: 10)),
            .counter(2, center: CGPoint(x: 30, y: 10)),
        ])
    }

    @Test func croppingShrinksTheCanvasAndShiftsLaterMarks() {
        let harness = CanvasHarness()
        harness.model.tool = .crop
        harness.drag(from: CGPoint(x: 20, y: 10), to: CGPoint(x: 80, y: 50))
        harness.press(keyCode: kVK_Return)

        #expect(harness.model.visibleRect == CGRect(x: 20, y: 10, width: 60, height: 40))
        #expect(harness.canvas.frame.size == CGSize(width: 60, height: 40))

        harness.model.tool = .line
        harness.drag(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 35, y: 25))

        #expect(harness.shapes == [.line(from: CGPoint(x: 25, y: 15), to: CGPoint(x: 55, y: 35))])
    }

    @Test func undoingACropRestoresTheCanvasSize() {
        let harness = CanvasHarness()
        harness.model.tool = .crop
        harness.drag(from: CGPoint(x: 20, y: 10), to: CGPoint(x: 80, y: 50))
        harness.press(keyCode: kVK_Return)

        harness.model.undo()

        #expect(harness.canvas.frame.size == CGSize(width: 100, height: 60))
    }

    @Test func dragsAreKeptInsideTheImage() {
        let harness = CanvasHarness()
        harness.model.tool = .rectangle

        harness.drag(from: CGPoint(x: 50, y: 30), to: CGPoint(x: 500, y: 500))

        #expect(harness.shapes == [.rectangle(CGRect(x: 50, y: 30, width: 50, height: 30))])
    }
}

@MainActor
struct EditorWindowTests {
    @Test func removingTheBackgroundKeepsTheCropAndMarksAndUndoesInOneStep() async throws {
        let original = Screenshot(
            image: TestImages.make(width: 400, height: 300), scale: 2, capturedAt: Date(),
            screenFrame: CGRect(x: 100, y: 200, width: 200, height: 150)
        )
        var sounds = 0
        let editor = AnnotationEditorWindowController(
            model: EditorModel(screenshot: original), playCutoutSound: { sounds += 1 }
        )
        let model = editor.model
        model.crop(to: CGRect(x: 20, y: 10, width: 160, height: 100))
        model.add(.redaction(CGRect(x: 60, y: 40, width: 24, height: 20)))
        model.add(.line(from: CGPoint(x: 100, y: 35), to: CGPoint(x: 130, y: 35)))
        model.add(.blur(CGRect(x: 105, y: 30, width: 20, height: 20)))
        let before = model.document
        _ = try model.flattened()

        let task = try #require(editor.removeBackground { image in
            #expect(image.width == 320 && image.height == 200)
            #expect(TestImages.pixel(of: image, x: 100, y: 80) == .blue)
            return FoundSubjects(outlines: [CGPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: nil)]) { _ in
                await TestImages.make(
                    width: 320, height: 200, background: .init(red: 0, green: 0, blue: 0, alpha: 0),
                    patchRect: CGRect(x: 190, y: 40, width: 110, height: 120)
                )
            }
        })
        await task.value
        #expect(sounds == 1)
        let result = try model.flattened()
        #expect(result.isCutout)
        #expect(result.screenFrame == CGRect(x: 120, y: 240, width: 160, height: 100))
        #expect(result.scale == 2 && result.capturedAt == original.capturedAt)
        #expect(TestImages.pixel(of: result.image, x: 180, y: 50).alpha == 255)
        #expect(TestImages.pixel(of: result.image, x: 189, y: 60).alpha == 0)
        #expect(TestImages.pixel(of: result.image, x: 100, y: 80) == .init(red: 0, green: 0, blue: 0, alpha: 255))
        #expect(TestImages.pixel(of: result.image, x: 190, y: 60) == .red)
        #expect(model.select(at: CGPoint(x: 50, y: 40)))
        #expect(model.selectedID == before.annotations.first?.id)

        model.undo()
        #expect(model.screenshot == original)
        #expect(model.document == before)
        #expect(try TestImages.pixel(of: model.flattened().image, x: 189, y: 60) == .blue)
        model.redo()
        #expect(try TestImages.pixel(of: model.flattened().image, x: 189, y: 60).alpha == 0)
    }

    @Test func noSubjectLeavesThePictureAndItsHistoryIntact() async throws {
        let model = makeModel()
        model.add(.rectangle(CGRect(x: 5, y: 5, width: 20, height: 20)))
        let before = model.document
        var errors = 0
        let editor = AnnotationEditorWindowController(
            model: model,
            showError: { _, _ in errors += 1 },
            playCutoutSound: { Issue.record("Nothing was cut out") }
        )
        editor.onPin = { _ in Issue.record("Cannot pin a work in progress") }
        let task = try #require(editor.removeBackground { _ in throw CaptureError.noSubject })
        #expect(editor.removeBackground() == nil)
        #expect(editor.pinToScreen() == nil)
        model.undo()
        await task.value

        #expect(errors == 1)
        #expect(!model.isBusy && !model.screenshot.isCutout)
        #expect(model.document == before)
        model.undo()
        #expect(model.document.isEmpty)
    }

    @Test func smallImagesGetTheMinimumWindowSize() {
        let size = AnnotationEditorWindowController.initialContentSize(
            for: CGSize(width: 200, height: 100),
            screenSize: CGSize(width: 1728, height: 1000)
        )

        #expect(size == CGSize(width: 900, height: 280 + EditorToolbarView.height))
    }

    @Test func largeImagesAreLimitedToMostOfTheScreen() {
        let size = AnnotationEditorWindowController.initialContentSize(
            for: CGSize(width: 3000, height: 2000),
            screenSize: CGSize(width: 2000, height: 1000)
        )

        #expect(size == CGSize(width: 1700, height: 850))
    }

    @Test func windowsAreCentredOnTheScreenTheyAreFor() {
        let secondScreen = CGRect(x: 1920, y: 0, width: 2560, height: 1400)

        let origin = NSWindow.originCentering(CGSize(width: 1000, height: 600), in: secondScreen)

        #expect(origin == CGPoint(x: 2700, y: 400))
    }

    @Test func aWindowTallerThanTheScreenKeepsItsTitleBarOnIt() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 800)

        let origin = NSWindow.originCentering(CGSize(width: 900, height: 1000), in: screen)

        #expect(origin.y + 1000 == screen.maxY)
    }

    @Test func theWindowIsNeverNarrowerThanItsToolbar() throws {
        let screenshot = Screenshot(
            image: TestImages.make(width: 40, height: 40),
            scale: 2,
            capturedAt: Date()
        )
        let editor = AnnotationEditorWindowController(screenshot: screenshot)
        editor.onClose = nil

        editor.window.layoutIfNeeded()

        let toolbar = try #require(
            editor.window.contentView?.subviews.first { $0 is NSHostingView<EditorToolbarView> }
        )
        for tool in EditorTool.allCases {
            editor.model.tool = tool
            #expect(toolbar.frame.width >= toolbar.fittingSize.width - 0.5)
            #expect(editor.window.contentMinSize.width >= toolbar.fittingSize.width - 0.5)
        }
    }

    @Test func thePrintKeepsItsPaperBorderAroundACroppedPicture() throws {
        let model = makeModel()
        let print = EditorPrintView(canvas: AnnotationCanvasView(model: model))
        let border = EditorPrintView.border
        #expect(print.frame.size == CGSize(width: 100 + border * 2, height: 60 + border * 2))

        model.crop(to: CGRect(x: 10, y: 10, width: 50, height: 30))

        #expect(print.canvas.frame == CGRect(x: border, y: border, width: 50, height: 30))
        #expect(print.frame.size == CGSize(width: 50 + border * 2, height: 30 + border * 2))
    }

    @Test func aVeryTallPictureIsFittedToTheWidthAndShownFromItsTop() throws {
        let screenshot = Screenshot(
            image: TestImages.make(width: 400, height: 8000),
            scale: 1,
            capturedAt: Date()
        )
        let editor = AnnotationEditorWindowController(screenshot: screenshot)
        editor.onClose = nil

        editor.zoomToFit()

        let scrollView = try #require(editor.window.contentView?.subviews.first { $0 is NSScrollView } as? NSScrollView)
        #expect(scrollView.magnification == 1)
        #expect(scrollView.documentVisibleRect.minY == 0)
    }

    @Test func aLargePictureIsStillFittedWhole() throws {
        let screenshot = Screenshot(
            image: TestImages.make(width: 3000, height: 2000),
            scale: 1,
            capturedAt: Date()
        )
        let editor = AnnotationEditorWindowController(screenshot: screenshot)
        editor.onClose = nil

        editor.zoomToFit()

        let scrollView = try #require(editor.window.contentView?.subviews.first { $0 is NSScrollView } as? NSScrollView)
        #expect(scrollView.documentVisibleRect.contains(editor.canvas.frame))
    }

    @Test func theWindowStaysOpenUntilCopyOrSaveIsDone() {
        let editor = AnnotationEditorWindowController(screenshot: makeScreenshot())
        editor.window.orderFrontRegardless()
        defer { editor.window.orderOut(nil) }

        editor.model.isExporting = true
        editor.window.performClose(nil)
        editor.window.close()
        #expect(editor.window.isVisible)

        editor.model.isExporting = false
        editor.window.performClose(nil)
        #expect(!editor.window.isVisible)
    }

    @Test func closingWithoutCopyOrSaveHandsTheResultBack() {
        let screenshot = makeScreenshot()
        let editor = AnnotationEditorWindowController(screenshot: screenshot)
        var results: [Screenshot?] = []
        editor.onClose = { results.append($0) }
        editor.model.add(.rectangle(CGRect(x: 5, y: 5, width: 30, height: 30)))

        editor.window.close()

        #expect(results.count == 1)
        let result = results.first ?? nil
        #expect(result != nil)
        #expect(result?.image !== screenshot.image)

        editor.window.makeKeyAndOrderFront(nil)
        defer { editor.window.orderOut(nil) }
        #expect(editor.window.isVisible)

        editor.window.close()

        #expect(!editor.window.isVisible)
        #expect(results.count == 1)
    }

    @Test func closingHandsBackTheEditorsDisplay() throws {
        let controller = AnnotationEditorController()
        let editor = AnnotationEditorWindowController(screenshot: makeScreenshot())
        let expectedDisplay = try #require(editor.window.screen?.displayID)
        var finishedDisplay: CGDirectDisplayID?
        controller.onFinish = { _, displayID in finishedDisplay = displayID }
        controller.keep(editor)

        editor.window.close()

        #expect(finishedDisplay == expectedDisplay)
    }

    @Test func closingWhileABoxIsStillBeingDrawnKeepsTheBox() throws {
        let editor = AnnotationEditorWindowController(screenshot: makeScreenshot())
        var results: [Screenshot?] = []
        editor.onClose = { results.append($0) }
        editor.model.tool = .redact
        func mouse(_ type: NSEvent.EventType, at point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type,
                location: editor.canvas.convert(point, to: nil),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: editor.window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )!
        }
        editor.canvas.mouseDown(with: mouse(.leftMouseDown, at: CGPoint(x: 10, y: 10)))
        editor.canvas.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: 40, y: 30)))

        editor.window.close()

        let result = try #require(results.first ?? nil)
        let black = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 255)
        #expect(TestImages.pixel(of: result.image, x: 50, y: 40) == black)

        editor.canvas.mouseUp(with: mouse(.leftMouseUp, at: CGPoint(x: 40, y: 30)))
        #expect(editor.model.document.annotations.count == 1)
    }

    @Test func pinningHandsOffTheEditedPixelsAndClosesTheEditor() async throws {
        let screenshot = Screenshot(
            image: TestImages.make(width: 200, height: 120),
            scale: 2,
            capturedAt: Date(),
            screenFrame: CGRect(x: 100, y: 200, width: 100, height: 60)
        )
        let controller = AnnotationEditorController()
        var pinned: [Screenshot] = []
        var closeResults: [Screenshot?] = []
        controller.onPin = { pinned.append($0) }
        controller.onFinish = { _, _ in Issue.record("Pinning should not open a thumbnail") }
        let editor = AnnotationEditorWindowController(screenshot: screenshot)
        controller.keep(editor, onClose: { closeResults.append($0) })
        editor.model.crop(to: CGRect(x: 10, y: 10, width: 40, height: 30))
        editor.model.add(.line(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 40, y: 20)))
        editor.window.orderFrontRegardless()
        defer { editor.window.orderOut(nil) }

        let task = try #require(editor.pinToScreen())
        #expect(editor.pinToScreen() == nil)
        await task.value

        let result = try #require(pinned.first)
        #expect(pinned.count == 1)
        #expect(result.screenFrame == CGRect(x: 110, y: 220, width: 40, height: 30))
        #expect(result.pointSize == CGSize(width: 40, height: 30))
        #expect(result.capturedAt == screenshot.capturedAt)
        #expect(TestImages.pixel(of: result.image, x: 40, y: 20) != .blue)
        #expect(closeResults.count == 1)
        #expect(closeResults[0] == nil)
        #expect(!editor.window.isVisible)
    }

    @Test(arguments: [true, false])
    func aFailedPinKeepsTheEditsInTheEditor(renderFails: Bool) async {
        let model = EditorModel(screenshot: makeScreenshot()) { _, _ in nil }
        if renderFails {
            model.add(.blur(CGRect(x: 5, y: 5, width: 20, height: 20)))
        } else {
            model.add(.rectangle(CGRect(x: 5, y: 5, width: 20, height: 20)))
        }
        let document = model.document
        var errorCount = 0
        let editor = AnnotationEditorWindowController(model: model) { _, _ in errorCount += 1 }
        editor.onPin = { _ in
            #expect(!renderFails)
            throw CaptureError.cannotEncodeImage
        }
        editor.onClose = { _ in Issue.record("Pinning failed and should leave the editor open") }
        editor.window.orderFrontRegardless()
        defer { editor.window.orderOut(nil) }

        let task = editor.pinToScreen()
        #expect((task == nil) == renderFails)
        await task?.value

        #expect(errorCount == 1)
        #expect(editor.window.isVisible)
        #expect(model.document == document)
        #expect(!model.isExporting)
    }

    @Test func aCopyDoesNotOverwriteWhatAnotherAppCopiedMeanwhile() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let model = makeModel()
        model.add(.rectangle(CGRect(x: 5, y: 5, width: 20, height: 20)))
        let document = model.document
        let editor = AnnotationEditorWindowController(
            model: model, pasteboard: pasteboard, showError: { error, _ in Issue.record(error) }
        )
        var closeResults: [Screenshot?] = []
        editor.onClose = { closeResults.append($0) }

        editor.copyImage(nil)
        #expect(model.isExporting)
        #expect(Clipboard.copy(text: "Newer", to: pasteboard))
        for _ in 0..<200 where model.isExporting && closeResults.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(pasteboard.string(forType: .string) == "Newer")
        #expect(closeResults.isEmpty)
        #expect(!model.isExporting)
        #expect(model.document == document)

        editor.copyImage(nil)
        for _ in 0..<200 where closeResults.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(closeResults == [nil])
        let edited = try model.flattened()
        #expect(pasteboard.data(forType: .png) == (try await ScreenshotWriter.pngData(for: edited)))
    }

    @Test(arguments: [false, true])
    func aFailedCloseKeepsTheEditsForRetryOrDiscard(discard: Bool) throws {
        let screenshot = Screenshot(
            image: TestImages.make(width: 200, height: 120, patchRect: CGRect(x: 30, y: 30, width: 6, height: 6)),
            scale: 2,
            capturedAt: Date()
        )
        var blurUnavailable = true
        let model = EditorModel(screenshot: screenshot) { rect, screenshot in
            blurUnavailable ? nil : BlurPatch.render(rect, of: screenshot)
        }
        let editor = AnnotationEditorWindowController(model: model)
        var results: [Screenshot?] = []
        editor.onClose = { results.append($0) }
        model.crop(to: CGRect(x: 10, y: 10, width: 40, height: 30))
        model.add(.blur(CGRect(x: 12, y: 12, width: 15, height: 15)))
        let document = model.document
        #expect(model.blurPatches(for: document.annotations).isEmpty)
        editor.window.orderFrontRegardless()
        defer { editor.window.orderOut(nil) }

        if discard {
            editor.window.close()
        } else {
            editor.window.performClose(nil)
        }

        #expect(editor.window.isVisible)
        #expect(results.isEmpty)
        #expect(model.document == document)
        let sheet = try #require(editor.window.attachedSheet)
        editor.window.endSheet(sheet, returnCode: discard ? .alertSecondButtonReturn : .alertFirstButtonReturn)

        if discard {
            let result = try #require(results.first)
            #expect(result == nil)
        } else {
            #expect(editor.window.isVisible)
            #expect(results.isEmpty)
            blurUnavailable = false
            #expect(model.blurPatches(for: document.annotations).isEmpty)
            editor.window.performClose(nil)

            let result = try #require(results.first ?? nil)
            #expect(result.image.width == 80)
            #expect(result.image.height == 60)
            #expect(TestImages.pixel(of: result.image, x: 12, y: 12) != .red)
        }
        #expect(!editor.window.isVisible)
        editor.window.close()
        #expect(editor.window.attachedSheet == nil)
        #expect(results.count == 1)
    }
}

@MainActor
struct QuitTests {
    @Test func quittingAsksFirstWhileAnEditorIsOpen() {
        let controller = AnnotationEditorController()
        let delegate = AppDelegate(editorController: controller)
        var questions = 0
        var answer = false
        delegate.confirmQuit = {
            questions += 1
            return answer
        }

        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateNow)
        #expect(questions == 0)

        let editor = AnnotationEditorWindowController(screenshot: makeScreenshot())
        controller.keep(editor)
        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateCancel)
        answer = true
        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateNow)
        #expect(questions == 2)

        editor.window.close()
    }

    @Test func cancellingQuitShowsOnlyOpenEditors() throws {
        let controller = AnnotationEditorController()
        let delegate = AppDelegate(editorController: controller)
        delegate.confirmQuit = { false }

        let openEditor = AnnotationEditorWindowController(screenshot: makeScreenshot())
        controller.keep(openEditor)
        let model = EditorModel(screenshot: makeScreenshot()) { _, _ in nil }
        model.add(.blur(CGRect(x: 5, y: 5, width: 20, height: 20)))
        let discardedEditor = AnnotationEditorWindowController(model: model)
        controller.keep(discardedEditor)
        discardedEditor.window.orderFrontRegardless()
        defer {
            openEditor.window.orderOut(nil)
            discardedEditor.window.orderOut(nil)
        }

        discardedEditor.window.close()
        let sheet = try #require(discardedEditor.window.attachedSheet)
        discardedEditor.window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        #expect(!discardedEditor.window.isVisible)

        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateCancel)

        #expect(openEditor.window.isVisible)
        #expect(!discardedEditor.window.isVisible)
    }

    @Test(arguments: [false, true])
    func pendingThumbnailsRequireOneConfirmationEvenWithEditors(editorOpen: Bool) {
        let thumbnails = ThumbnailController()
        let editors = AnnotationEditorController()
        let delegate = AppDelegate(thumbnailController: thumbnails, editorController: editors)
        var questions = 0
        var answer = false
        delegate.confirmQuit = {
            questions += 1
            return answer
        }
        for _ in 0..<(ThumbnailLayout.maximumCount + 2) {
            thumbnails.show(makeScreenshot())
        }
        defer {
            while let card = thumbnails.cards.first {
                card.onClose?()
            }
        }
        let editor = editorOpen ? AnnotationEditorWindowController(screenshot: makeScreenshot()) : nil
        if let editor { editors.keep(editor) }
        defer { editor?.window.close() }

        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateCancel)
        #expect(questions == 1)
        #expect(thumbnails.pendingCount == ThumbnailLayout.maximumCount + 2)
        answer = true
        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateNow)
        #expect(questions == 2)

        if !editorOpen {
            while let card = thumbnails.cards.first {
                card.onClose?()
            }
            #expect(delegate.applicationShouldTerminate(NSApp) == .terminateNow)
            #expect(questions == 2)
        }
    }
}

@MainActor
func makeScreenshot() -> Screenshot {
    Screenshot(image: TestImages.make(width: 200, height: 120), scale: 2, capturedAt: Date())
}

@MainActor
func makeModel() -> EditorModel {
    EditorModel(screenshot: makeScreenshot())
}

@MainActor
final class CanvasHarness {
    let model = makeModel()
    let canvas: AnnotationCanvasView
    let window: NSWindow

    init() {
        canvas = AnnotationCanvasView(model: model)
        window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: .borderless,
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        let container = FlippedView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        container.addSubview(canvas)
        window.contentView = container
    }

    var shapes: [Annotation.Shape] {
        model.document.annotations.map(\.shape)
    }

    func drag(from: CGPoint, to: CGPoint, modifiers: NSEvent.ModifierFlags = []) {
        stroke(through: [from, to], modifiers: modifiers)
    }

    func stroke(through points: [CGPoint], modifiers: NSEvent.ModifierFlags = []) {
        canvas.mouseDown(with: event(.leftMouseDown, at: points[0], modifiers: modifiers))
        for point in points.dropFirst() {
            canvas.mouseDragged(with: event(.leftMouseDragged, at: point, modifiers: modifiers))
        }
        canvas.mouseUp(with: event(.leftMouseUp, at: points[points.count - 1], modifiers: modifiers))
    }

    func click(at point: CGPoint) {
        canvas.mouseDown(with: event(.leftMouseDown, at: point))
        canvas.mouseUp(with: event(.leftMouseUp, at: point))
    }

    func mouseDown(at point: CGPoint) {
        canvas.mouseDown(with: event(.leftMouseDown, at: point))
    }

    func mouseDragged(to point: CGPoint) {
        canvas.mouseDragged(with: event(.leftMouseDragged, at: point))
    }

    func mouseUp(at point: CGPoint) {
        canvas.mouseUp(with: event(.leftMouseUp, at: point))
    }

    func renderedPixel(at point: CGPoint) -> TestImages.RGBA {
        let bounds = canvas.bounds
        let context = CGContext(
            data: nil,
            width: Int(bounds.width),
            height: Int(bounds.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        canvas.draw(bounds)
        NSGraphicsContext.restoreGraphicsState()
        return TestImages.pixel(of: context.makeImage()!, x: Int(point.x), y: Int(point.y))
    }

    func doubleClick(at point: CGPoint) {
        canvas.mouseDown(with: event(.leftMouseDown, at: point, clickCount: 1))
        canvas.mouseUp(with: event(.leftMouseUp, at: point, clickCount: 1))
        canvas.mouseDown(with: event(.leftMouseDown, at: point, clickCount: 2))
        canvas.mouseUp(with: event(.leftMouseUp, at: point, clickCount: 2))
    }

    func press(
        keyCode: Int,
        characters: String = "",
        modifiers: NSEvent.ModifierFlags = [],
        isRepeat: Bool = false
    ) {
        canvas.keyDown(with: key(keyCode, characters: characters, modifiers: modifiers, isRepeat: isRepeat))
    }

    func key(
        _ keyCode: Int,
        characters: String = "",
        modifiers: NSEvent.ModifierFlags = [],
        isRepeat: Bool = false
    ) -> NSEvent {
        let arrows = [
            kVK_LeftArrow: NSLeftArrowFunctionKey, kVK_RightArrow: NSRightArrowFunctionKey,
            kVK_UpArrow: NSUpArrowFunctionKey, kVK_DownArrow: NSDownArrowFunctionKey,
        ]
        let characters = arrows[keyCode].flatMap(Unicode.Scalar.init).map(String.init) ?? characters
        return NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: isRepeat,
            keyCode: UInt16(keyCode)
        )!
    }

    private func event(
        _ type: NSEvent.EventType,
        at point: CGPoint,
        modifiers: NSEvent.ModifierFlags = [],
        clickCount: Int = 1
    ) -> NSEvent {
        NSEvent.mouseEvent(
            with: type,
            location: canvas.convert(point, to: nil),
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: clickCount,
            pressure: 1
        )!
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
