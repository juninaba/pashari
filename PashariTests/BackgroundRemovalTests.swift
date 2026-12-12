import AppKit
import CoreImage
import Testing

@testable import Pashari

@MainActor
struct BackgroundRemovalTests {
    private let clear = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 0)

    @Test func applyingAMaskKeepsTheOriginalAlphaAndPixelPositions() throws {
        let image = TestImages.make(
            width: 80, height: 40,
            background: .init(red: 0, green: 0, blue: 255, alpha: 128)
        )
        let mask = TestImages.make(
            width: 80, height: 40,
            background: .init(red: 0, green: 0, blue: 0, alpha: 255),
            patch: .init(red: 255, green: 255, blue: 255, alpha: 255),
            patchRect: CGRect(x: 10, y: 2, width: 30, height: 12)
        )

        let cutout = try BackgroundRemover.apply(CIImage(cgImage: mask), to: image)

        #expect(cutout.width == image.width && cutout.height == image.height)
        #expect(cutout.colorSpace == image.colorSpace)
        #expect(TestImages.pixel(of: cutout, x: 20, y: 8) == TestImages.pixel(of: image, x: 20, y: 8))
        #expect(TestImages.pixel(of: cutout, x: 20, y: 32) == clear)
    }

    @Test func removingTheBackgroundKeepsEditsAlignedAcrossCropsUndoAndPin() async throws {
        let screenshot = Screenshot(
            image: TestImages.make(width: 200, height: 120), scale: 2, capturedAt: Date(),
            screenFrame: CGRect(x: 100, y: 200, width: 100, height: 60)
        )
        let editor = AnnotationEditorWindowController(screenshot: screenshot)
        let model = editor.model
        model.crop(to: CGRect(x: 10, y: 5, width: 70, height: 45))
        model.add(.redaction(CGRect(x: 46, y: 24, width: 10, height: 8)))
        let before = model.document
        var pinned: Screenshot?
        editor.onPin = { pinned = $0 }
        let task = try #require(editor.removeBackground { image in
            #expect(image.width == 140 && image.height == 90)
            // Annotations stay editable, outside the image Vision sees.
            #expect(TestImages.pixel(of: image, x: 80, y: 46) == .blue)
            return TestImages.make(
                width: image.width, height: image.height, background: clear,
                patchRect: CGRect(x: 50, y: 10, width: 20, height: 24)
            )
        })
        #expect(model.isBusy)
        #expect(editor.removeBackground() == nil)
        #expect(editor.pinToScreen() == nil)
        model.undo()
        #expect(model.document == before)
        await task.value

        #expect(!model.isBusy)
        #expect(model.document.annotations == before.annotations)
        #expect(try model.flattened().isCutout)
        model.undo()
        #expect(model.document == before)
        #expect(try !model.flattened().isCutout)
        model.redo()
        model.crop(to: CGRect(x: 20, y: 10, width: 50, height: 30))
        await editor.pinToScreen()?.value

        let result = try #require(pinned)
        #expect(result.isCutout)
        #expect(result.image.width == 100 && result.image.height == 60)
        #expect(result.scale == 2 && result.capturedAt == screenshot.capturedAt)
        #expect(result.screenFrame == CGRect(x: 120, y: 220, width: 50, height: 30))
        #expect(TestImages.pixel(of: result.image, x: 4, y: 4) == clear)
        #expect(TestImages.pixel(of: result.image, x: 40, y: 10) == .red)
        #expect(TestImages.pixel(of: result.image, x: 60, y: 36) == .init(red: 0, green: 0, blue: 0, alpha: 255))
    }

    @Test func theGridIsOnlyInThePreviewAndBlurDoesNotBringBackTheBackground() throws {
        let harness = CanvasHarness()
        let model = harness.model
        model.add(.blur(CGRect(x: 0, y: 0, width: 30, height: 30)))
        #expect(try TestImages.pixel(of: model.flattened().image, x: 10, y: 10) == .blue)
        let cutout = TestImages.make(
            width: 200, height: 120, background: clear,
            patchRect: CGRect(x: 160, y: 40, width: 20, height: 20)
        )
        model.applyCutout(cutout)
        let background = harness.renderedPixel(at: CGPoint(x: 5, y: 5))
        #expect(background.alpha == 255 && background != .blue)
        #expect(try TestImages.pixel(of: model.flattened().image, x: 10, y: 10) == clear)
        model.undo()
        #expect(try TestImages.pixel(of: model.flattened().image, x: 10, y: 10) == .blue)
    }

    @Test func replacingTheRedoHistoryReleasesTheCutoutAndItsBlur() {
        let cutoutReleased = DispatchSemaphore(value: 0)
        let blurReleased = DispatchSemaphore(value: 0)
        let screenshot = Screenshot(image: TestImages.make(width: 60, height: 40), scale: 1, capturedAt: Date())
        let model = EditorModel(screenshot: screenshot) { _ in TestImages.tracked(released: blurReleased) }
        model.applyCutout(TestImages.tracked(released: cutoutReleased))
        model.add(.blur(CGRect(x: 5, y: 5, width: 30, height: 20)))
        _ = model.blurredImage(for: model.document.annotations)

        model.undo()
        model.undo()
        model.add(.line(from: .zero, to: CGPoint(x: 40, y: 20)))

        #expect(!model.canRedo)
        #expect(cutoutReleased.wait(timeout: .now()) == .success)
        #expect(blurReleased.wait(timeout: .now()) == .success)
    }

    @Test func blurReplacesTheOriginalPixelsOfAThinSubject() throws {
        let harness = CanvasHarness()
        let model = harness.model
        let context = try #require(CGContext(
            data: nil, width: 200, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        for index in 0..<50 {
            context.setFillColor(CGColor(gray: index.isMultiple(of: 2) ? 0 : 1, alpha: 1))
            context.fill(CGRect(x: index * 4, y: 56, width: 4, height: 8))
        }
        model.add(.blur(CGRect(x: 20, y: 10, width: 60, height: 40)))
        model.applyCutout(try #require(context.makeImage()))

        let blurred = try #require(model.blurredImage(for: model.document.annotations))
        let output = try model.flattened().image
        for x in [98, 102] {
            let expected = TestImages.pixel(of: blurred, x: x, y: 60)
            #expect(expected.alpha > 0 && expected.alpha < 255)
            #expect(TestImages.pixel(of: output, x: x, y: 60) == expected)
        }
        #expect(TestImages.pixel(of: output, x: 10, y: 60).alpha == 255)
        let dark = harness.renderedPixel(at: CGPoint(x: 49, y: 30))
        let light = harness.renderedPixel(at: CGPoint(x: 51, y: 30))
        #expect(dark.alpha == 255 && light.alpha == 255)
        #expect(abs(Int(light.red) - Int(dark.red)) < 5)
    }

    @Test(.takesTurnsOnTheScreen, arguments: [true, false])
    func removalFailureLeavesRecordingRunningAndAllowsRetry(noSubject: Bool) async throws {
        let recording = RecordingControlPanel()
        recording.onInterrupt = { Issue.record("Background removal interrupted recording") }
        recording.show(.recording(elapsed: 1, bytes: 100))
        recording.orderFrontRegardless()
        defer { recording.close() }
        let model = makeModel()
        var errors: [Error] = []
        let editor = AnnotationEditorWindowController(model: model) { error, _ in errors.append(error) }
        defer { editor.window.close() }
        let failure: CaptureError = noSubject ? .noSubjectFound : .cannotApplyEdits
        await editor.removeBackground { _ in throw failure }?.value

        #expect(errors.isEmpty)
        let feedback = try #require(NSApp.windows.first { $0.isVisible && $0.contentView is CaptureFeedbackView })
        defer { feedback.orderOut(nil) }
        #expect(feedback.styleMask.contains(.nonactivatingPanel))
        #expect(feedback.ignoresMouseEvents)
        let message = feedback.contentView?.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.first
        let expected = noSubject ? failure.localizedDescription : String(localized: "The background could not be removed")
        #expect(message == expected)
        #expect(!model.isBusy && !model.canUndo)
        #expect(try model.flattened().image === model.screenshot.image)
        await editor.removeBackground { $0 }?.value
        #expect(model.canUndo)
        #expect(try model.flattened().isCutout)
    }

    @Test func closingCancelsRemovalAndReturnsThePreviousEdits() async throws {
        let model = makeModel()
        let editor = AnnotationEditorWindowController(model: model) { error, _ in Issue.record(error) }
        model.crop(to: CGRect(x: 10, y: 10, width: 30, height: 20))
        var returned: Screenshot?
        editor.onClose = { returned = $0 }
        let task = try #require(editor.removeBackground { image in
            editor.window.close()
            return image
        })
        await task.value

        #expect(task.isCancelled)
        #expect(model.document.cutout == nil)
        let result = try #require(returned)
        #expect(!result.isCutout)
        #expect(result.pointSize == CGSize(width: 30, height: 20))
    }
}
