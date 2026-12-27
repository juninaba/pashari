import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing

@testable import Pashari

@MainActor
struct ColorFormatTests {
    @Test func coloursAreWrittenAsInCSS() {
        let color = PickedColor(red: 28, green: 118, blue: 207)

        #expect(ColorFormat.hex.code(for: color) == "#1C76CF")
        #expect(ColorFormat.rgb.code(for: color) == "rgb(28, 118, 207)")
        #expect(ColorFormat.hsl.code(for: color) == "hsl(210, 76%, 46%)")
    }

    @Test(arguments: [
        ([0, 0, 0], "hsl(0, 0%, 0%)"),
        ([255, 255, 255], "hsl(0, 0%, 100%)"),
        ([128, 128, 128], "hsl(0, 0%, 50%)"),
        ([255, 0, 0], "hsl(0, 100%, 50%)"),
        ([0, 255, 0], "hsl(120, 100%, 50%)"),
        ([0, 0, 255], "hsl(240, 100%, 50%)"),
        ([255, 0, 255], "hsl(300, 100%, 50%)"),
        // 359.8°, which is not written 360.
        ([255, 0, 1], "hsl(0, 100%, 50%)"),
    ] as [([UInt8], String)])
    func hslCoversTheWholeCircle(rgb: [UInt8], code: String) {
        let color = PickedColor(red: rgb[0], green: rgb[1], blue: rgb[2])
        #expect(ColorFormat.hsl.code(for: color) == code)
    }

    @Test func seeThroughColoursKeepTheirAlpha() {
        let half = PickedColor(red: 255, green: 0, blue: 0, alpha: 128)
        #expect(ColorFormat.hex.code(for: half) == "#FF000080")
        #expect(ColorFormat.rgb.code(for: half) == "rgba(255, 0, 0, 0.5)")
        #expect(ColorFormat.hsl.code(for: half) == "hsla(0, 100%, 50%, 0.5)")

        // Two decimals would say 1.0.
        let nearlyOpaque = PickedColor(red: 0, green: 0, blue: 0, alpha: 254)
        #expect(ColorFormat.rgb.code(for: nearlyOpaque) == "rgba(0, 0, 0, 0.996)")
    }

    @Test func theFormatIsRemembered() {
        let defaults = makeColorDefaults()
        #expect(Preferences.colorFormat(in: defaults) == .hex)

        Eyedropper(defaults: defaults) { throw CaptureError.cannotApplyEdits }.format = .hsl

        #expect(Eyedropper(defaults: defaults) { throw CaptureError.cannotApplyEdits }.format == .hsl)
    }
}

@MainActor
struct PixelSamplerTests {
    @Test func readsTheExactPixelUpToTheEdges() {
        let red = CGRect(x: 19, y: 11, width: 1, height: 1)
        let sampler = PixelSampler(image: TestImages.make(width: 20, height: 12, patchRect: red))

        #expect(sampler.color(at: PixelPoint(x: 19, y: 11)) == PickedColor(red: 255, green: 0, blue: 0))
        #expect(sampler.color(at: PixelPoint(x: 18, y: 11)) == PickedColor(red: 0, green: 0, blue: 255))
        #expect(sampler.color(at: PixelPoint(x: 19, y: 10)) == PickedColor(red: 0, green: 0, blue: 255))
        #expect(sampler.color(at: PixelPoint(x: 20, y: 11)) == nil)
        #expect(sampler.clamped(PixelPoint(x: 20, y: -3)) == PixelPoint(x: 19, y: 0))
    }

    /// Screenshots carry the colour space of their display. The bytes of the
    /// bitmap are not the numbers a web page would use.
    @Test func coloursAreConvertedToSRGB() throws {
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(
            CGContext(
                data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: p3,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(CGColor(srgbRed: 200 / 255, green: 60 / 255, blue: 40 / 255, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let stored = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        #expect(stored[0] < 195)

        let image = try #require(context.makeImage())
        let color = try #require(PixelSampler(image: image).color(at: PixelPoint(x: 1, y: 1)))

        #expect(abs(Int(color.red) - 200) <= 1)
        #expect(abs(Int(color.green) - 60) <= 1)
        #expect(abs(Int(color.blue) - 40) <= 1)
    }

    @Test func theAverageIsOfTheMarkedPixelsInsideTheImage() {
        // Red over the left quarter.
        let image = TestImages.make(width: 40, height: 10, patchRect: CGRect(x: 0, y: 0, width: 10, height: 10))
        let sampler = PixelSampler(image: image)

        #expect(sampler.average(in: CGRect(x: 0, y: 0, width: 40, height: 10)) == PickedColor(red: 64, green: 0, blue: 191))
        #expect(sampler.average(in: CGRect(x: -20, y: -5, width: 40, height: 30)) == PickedColor(red: 128, green: 0, blue: 128))
        #expect(sampler.average(in: CGRect(x: 50, y: 0, width: 5, height: 5)) == nil)
    }

    /// Read in several strips.
    @Test func largeAreasAreReadWhole() {
        // Red over the bottom half of the last rows and nowhere else.
        let image = TestImages.make(
            width: 1500, height: 2000, patchRect: CGRect(x: 0, y: 1000, width: 1500, height: 1000)
        )
        let sampler = PixelSampler(image: image)
        let all = CGRect(x: 0, y: 0, width: 1500, height: 2000)

        #expect(sampler.average(in: all) == PickedColor(red: 128, green: 0, blue: 128))
        // Pure blue is darker than pure red.
        let darkest = sampler.darkest(in: all, near: PixelPoint(x: 700, y: 1990))
        #expect(darkest?.color == PickedColor(red: 0, green: 0, blue: 255))
        #expect(darkest?.point == PixelPoint(x: 700, y: 999))
    }

    @Test func transparentPixelsDoNotDarkenTheResult() {
        let clear = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 0)
        let white = TestImages.RGBA(red: 255, green: 255, blue: 255, alpha: 255)
        let image = TestImages.make(
            width: 10, height: 10, background: clear, patch: white, patchRect: CGRect(x: 0, y: 0, width: 5, height: 10)
        )
        let sampler = PixelSampler(image: image)
        let all = CGRect(x: 0, y: 0, width: 10, height: 10)

        #expect(sampler.color(at: PixelPoint(x: 7, y: 5)) == nil)
        #expect(sampler.average(in: all) == PickedColor(red: 255, green: 255, blue: 255, alpha: 128))
        #expect(sampler.darkest(in: all, near: PixelPoint(x: 7, y: 5))?.color == PickedColor(red: 255, green: 255, blue: 255))
        #expect(sampler.darkest(in: CGRect(x: 6, y: 0, width: 4, height: 4), near: PixelPoint(x: 7, y: 2)) == nil)
    }

    /// The smooth edges of a letter are lighter than its strokes.
    @Test func theDarkestPixelOfTextIsItsRealColour() throws {
        let ink = AnnotationColor.blue
        let model = EditorModel(
            screenshot: Screenshot(
                image: TestImages.make(width: 200, height: 120, background: .init(red: 255, green: 255, blue: 255, alpha: 255)),
                scale: 2, capturedAt: Date()
            )
        )
        model.color = ink
        model.size = .large
        model.add(.text("Hi", origin: CGPoint(x: 10, y: 10)))
        let sampler = PixelSampler(image: try model.flattened().image)

        let darkest = try #require(
            sampler.darkest(in: CGRect(x: 0, y: 0, width: 200, height: 120), near: PixelPoint(x: 30, y: 40))
        )

        let expected = ink.cgColor.components!.map { Int(($0 * 255).rounded()) }
        #expect(abs(Int(darkest.color.red) - expected[0]) <= 1)
        #expect(abs(Int(darkest.color.green) - expected[1]) <= 1)
        #expect(abs(Int(darkest.color.blue) - expected[2]) <= 1)
    }

    @Test func theMagnifierIsTransparentPastTheEdge() throws {
        let sampler = PixelSampler(image: TestImages.make(width: 20, height: 12, patchRect: CGRect(x: 0, y: 0, width: 1, height: 1)))

        let magnified = try #require(sampler.magnified(PixelSampler.nearby(PixelPoint(x: 0, y: 0))))

        let middle = PixelSampler.nearbyRadius
        #expect(magnified.width == middle * 2 + 1)
        #expect(TestImages.pixel(of: magnified, x: middle, y: middle) == .red)
        #expect(TestImages.pixel(of: magnified, x: middle + 1, y: middle) == .blue)
        #expect(TestImages.pixel(of: magnified, x: middle, y: middle + 1) == .blue)
        #expect(TestImages.pixel(of: magnified, x: middle - 1, y: middle).alpha == 0)
        #expect(TestImages.pixel(of: magnified, x: middle, y: middle - 1).alpha == 0)
    }
}

/// The tool in the editor's window, as far as events without a real pointer
/// reach. Points are in the canvas's coordinates; there are two pixels per
/// point.
@MainActor
struct EyedropperToolTests {
    private let red = PickedColor(red: 255, green: 0, blue: 0)
    private let blue = PickedColor(red: 0, green: 0, blue: 255)

    @Test func pointingShowsThePixelAndAClickCopiesIt() {
        // Pixel (61, 40) is the only red one.
        let editor = EyedropperHarness(patchRect: CGRect(x: 61, y: 40, width: 1, height: 1))

        editor.move(to: CGPoint(x: 30.4, y: 20.4))
        #expect(editor.eyedropper.sample?.pixel == PixelPoint(x: 60, y: 40))
        #expect(editor.eyedropper.sample?.color == blue)
        editor.move(to: CGPoint(x: 30.6, y: 20.4))
        #expect(editor.eyedropper.sample?.color == red)
        #expect(editor.copied.isEmpty)

        editor.click(at: CGPoint(x: 30.6, y: 20.4))

        #expect(editor.copied == ["#FF0000"])
        #expect(editor.eyedropper.lastCopied == red)
        #expect(editor.eyedropper.justCopied == "#FF0000")
        // Picking a colour is not a change to the picture.
        #expect(editor.model.document.isEmpty)
        #expect(!editor.model.canUndo)
    }

    @Test func zoomingDoesNotMoveThePixel() throws {
        let editor = EyedropperHarness(patchRect: CGRect(x: 61, y: 40, width: 1, height: 1))
        let scrollView = try #require(editor.controller.canvas.enclosingScrollView)

        for zoom in [0.37, 1, 8] {
            scrollView.magnification = zoom
            editor.click(at: CGPoint(x: 30.75, y: 20.25))
            #expect(editor.eyedropper.sample?.pixel == PixelPoint(x: 61, y: 40))
        }

        #expect(editor.copied == ["#FF0000", "#FF0000", "#FF0000"])
    }

    @Test func theFarEdgeBelongsToTheLastPixel() {
        let editor = EyedropperHarness(patchRect: CGRect(x: 199, y: 119, width: 1, height: 1))

        editor.move(to: CGPoint(x: 100, y: 60))
        #expect(editor.eyedropper.sample?.pixel == PixelPoint(x: 199, y: 119))
        editor.click(at: CGPoint(x: 100, y: 60))

        #expect(editor.copied == ["#FF0000"])
    }

    @Test func aDragCopiesTheAverageAndMarksNothing() {
        // The left half of the marked pixels, x 20...39, is red.
        let editor = EyedropperHarness(patchRect: CGRect(x: 20, y: 20, width: 10, height: 20))

        editor.mouse(.leftMouseDown, at: CGPoint(x: 10.1, y: 10.1))
        editor.mouse(.leftMouseDragged, at: CGPoint(x: 19.9, y: 19.9))
        #expect(editor.eyedropper.sample?.area == CGRect(x: 20, y: 20, width: 20, height: 20))
        editor.press(kVK_Return)
        editor.mouse(.leftMouseUp, at: CGPoint(x: 19.9, y: 19.9))

        #expect(editor.copied == ["#800080"])
        #expect(editor.eyedropper.sample?.area == nil)
        #expect(editor.model.document.isEmpty)
    }

    @Test func aDragThatEndsOutsideThePictureCopiesAndPutsTheMagnifierAway() {
        let editor = EyedropperHarness(patchRect: CGRect(x: 180, y: 100, width: 20, height: 20))

        editor.mouse(.leftMouseDown, at: CGPoint(x: 90.1, y: 50.1))
        editor.mouse(.leftMouseDragged, at: CGPoint(x: 130, y: 70))
        editor.mouse(.leftMouseUp, at: CGPoint(x: 130, y: 70))

        #expect(editor.copied == ["#FF0000"])
        #expect(editor.eyedropper.sample == nil)
        #expect(editor.overlay.loupe.isHidden)

        editor.mouse(.leftMouseDown, at: CGPoint(x: 90.1, y: 50.1))
        editor.mouse(.leftMouseDragged, at: CGPoint(x: 130, y: 70))
        editor.press(kVK_Escape)
        editor.mouse(.leftMouseUp, at: CGPoint(x: 130, y: 70))

        #expect(editor.copied == ["#FF0000"])
        #expect(editor.overlay.loupe.isHidden)
    }

    @Test func theMagnifierStaysAwayWhenTheWindowWentToTheBackDuringAPress() {
        let editor = EyedropperHarness()
        editor.mouse(.leftMouseDown, at: CGPoint(x: 10, y: 10))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: editor.controller.window)
        editor.mouse(.leftMouseUp, at: CGPoint(x: 10, y: 10))

        #expect(editor.copied.isEmpty)
        #expect(editor.overlay.loupe.isHidden)
    }

    @Test func escapeCancelsAPressAndTheMagnifierGoesOnFromThePointer() {
        let editor = EyedropperHarness(patchRect: CGRect(x: 0, y: 0, width: 100, height: 120))

        editor.mouse(.leftMouseDown, at: CGPoint(x: 10, y: 10))
        editor.press(kVK_Escape)
        editor.mouse(.leftMouseDragged, at: CGPoint(x: 60.1, y: 40.1))
        editor.mouse(.leftMouseUp, at: CGPoint(x: 60.1, y: 40.1))

        #expect(editor.copied.isEmpty)
        #expect(editor.eyedropper.sample?.pixel == PixelPoint(x: 120, y: 80))
        #expect(editor.eyedropper.sample?.color == blue)
    }

    /// The area ends at the pointer, not at the pixel that was there before.
    @Test func scrollingDuringADragMovesTheEndOfTheArea() throws {
        let editor = EyedropperHarness()
        let clipView = try #require(editor.controller.canvas.enclosingScrollView?.contentView)
        clipView.enclosingScrollView?.magnification = 8
        clipView.scroll(to: .zero)
        editor.mouse(.leftMouseDown, at: CGPoint(x: 10.1, y: 5.1))
        editor.mouse(.leftMouseDragged, at: CGPoint(x: 15.1, y: 10.1))
        #expect(editor.eyedropper.sample?.area == CGRect(x: 20, y: 10, width: 11, height: 11))

        editor.changeFlags(.option)
        clipView.scroll(to: CGPoint(x: 0, y: clipView.bounds.minY + 10))

        #expect(editor.eyedropper.sample?.area == CGRect(x: 20, y: 10, width: 11, height: 31))
        #expect(editor.eyedropper.sample?.picksDarkest == true)
    }

    @Test func aShakyClickIsNotADrag() {
        let editor = EyedropperHarness(patchRect: CGRect(x: 20, y: 20, width: 2, height: 2))

        editor.mouse(.leftMouseDown, at: CGPoint(x: 10.2, y: 10.2))
        editor.mouse(.leftMouseDragged, at: CGPoint(x: 11.5, y: 10.2))
        editor.mouse(.leftMouseUp, at: CGPoint(x: 11.5, y: 10.2))

        #expect(editor.copied == ["#FF0000"])
    }

    @Test func optionPicksTheDarkestPixelNearby() {
        // Blue is darker than red.
        let editor = EyedropperHarness(patchRect: CGRect(x: 0, y: 0, width: 62, height: 120))

        editor.move(to: CGPoint(x: 30.2, y: 20.2))
        #expect(editor.eyedropper.sample?.color == red)
        editor.changeFlags(.option)
        #expect(editor.eyedropper.sample?.color == blue)
        #expect(editor.eyedropper.sample?.darkestPixel == PixelPoint(x: 62, y: 40))
        editor.click(at: CGPoint(x: 30.2, y: 20.2), modifiers: .option)
        editor.changeFlags([])

        #expect(editor.copied == ["#0000FF"])
        #expect(editor.eyedropper.sample?.color == red)
    }

    @Test func theKeyboardMovesCopiesAndChangesTheFormat() {
        let editor = EyedropperHarness(patchRect: CGRect(x: 61, y: 41, width: 1, height: 1))
        editor.move(to: CGPoint(x: 30.2, y: 20.2))

        editor.press(kVK_RightArrow)
        editor.press(kVK_DownArrow)
        #expect(editor.eyedropper.sample?.pixel == PixelPoint(x: 61, y: 41))
        editor.press(kVK_Return)
        editor.press(kVK_ANSI_2)
        editor.press(kVK_Return)
        editor.press(kVK_ANSI_3)
        editor.press(kVK_Return)

        #expect(editor.copied == ["#FF0000", "rgb(255, 0, 0)", "hsl(0, 100%, 50%)"])
        editor.press(kVK_ANSI_1)
        editor.eyedropper.copyAgain()
        #expect(editor.copied.last == "#FF0000")
    }

    @Test func shiftAndTheArrowsMarkAnArea() {
        let editor = EyedropperHarness(patchRect: CGRect(x: 60, y: 40, width: 1, height: 2))
        editor.move(to: CGPoint(x: 30.2, y: 20.2))

        editor.press(kVK_RightArrow, .shift)
        editor.press(kVK_DownArrow, .shift)
        #expect(editor.eyedropper.sample?.area == CGRect(x: 60, y: 40, width: 2, height: 2))
        editor.press(kVK_Return)
        #expect(editor.copied == ["#800080"])

        editor.press(kVK_Escape)
        #expect(editor.eyedropper.sample?.area == nil)
        #expect(editor.eyedropper.sample?.pixel == PixelPoint(x: 61, y: 41))
    }

    @Test func theArrowsStopAtTheEdge() {
        let editor = EyedropperHarness()
        editor.move(to: .zero)

        editor.press(kVK_LeftArrow)
        editor.press(kVK_UpArrow)

        #expect(editor.eyedropper.sample?.pixel == PixelPoint(x: 0, y: 0))
    }

    @Test func theLetterIChoosesTheTool() {
        let editor = EyedropperHarness()
        editor.model.tool = .pen
        editor.press(kVK_ANSI_I, .command, characters: "i")
        #expect(editor.model.tool == .pen)
        editor.press(kVK_ANSI_I, characters: "i")
        #expect(editor.model.tool == .eyedropper)
    }

    @Test func otherToolsKeepTheirKeys() {
        let editor = EyedropperHarness()
        editor.model.add(.redaction(CGRect(x: 10, y: 10, width: 20, height: 20)))
        editor.model.tool = .select
        editor.model.select(at: CGPoint(x: 15, y: 15))

        editor.press(kVK_LeftArrow)
        editor.press(kVK_Return)
        editor.press(kVK_ANSI_2)
        #expect(editor.eyedropper.sample == nil)
        #expect(editor.eyedropper.format == .hex)
        #expect(editor.copied.isEmpty)
        editor.press(kVK_Escape)
        #expect(editor.model.selectedID == nil)
    }

    @Test func aBoxStillBeingDrawnIsKeptWhenTheKeySwitchesTools() {
        let editor = EyedropperHarness()
        editor.model.tool = .redact
        editor.mouse(.leftMouseDown, at: CGPoint(x: 10, y: 10))
        editor.mouse(.leftMouseDragged, at: CGPoint(x: 40, y: 30))

        editor.press(kVK_ANSI_I, characters: "i")
        editor.mouse(.leftMouseUp, at: CGPoint(x: 40, y: 30))

        #expect(editor.model.document.annotations.map(\.shape) == [.redaction(CGRect(x: 10, y: 10, width: 30, height: 20))])
        #expect(editor.copied.isEmpty)
    }

    // MARK: - Secrets

    /// Neither the code, the average, the darkest pixel nor the magnifier
    /// may show what is under a black box.
    @Test func nothingUnderABlackBoxCanBeRead() throws {
        // The secret is the red patch, x 40...59 and y 40...59.
        let editor = EyedropperHarness(patchRect: CGRect(x: 40, y: 40, width: 20, height: 20))
        editor.model.add(.redaction(CGRect(x: 20, y: 20, width: 10, height: 10)))
        editor.model.tool = .eyedropper

        editor.click(at: CGPoint(x: 25, y: 25))
        editor.mouse(.leftMouseDown, at: CGPoint(x: 20, y: 20))
        editor.mouse(.leftMouseDragged, at: CGPoint(x: 29.9, y: 29.9))
        editor.mouse(.leftMouseUp, at: CGPoint(x: 29.9, y: 29.9))
        editor.click(at: CGPoint(x: 25, y: 25), modifiers: .option)

        #expect(editor.copied == ["#000000", "#000000", "#000000"])
        let magnified = try #require(editor.eyedropper.sample?.magnified)
        for x in 0..<magnified.width {
            for y in 0..<magnified.height {
                #expect(TestImages.pixel(of: magnified, x: x, y: y).red == 0)
            }
        }
    }

    @Test func whatWasCroppedAwayIsOutOfReach() throws {
        // Red just outside the crop.
        let editor = EyedropperHarness(patchRect: CGRect(x: 0, y: 0, width: 40, height: 120))
        editor.model.crop(to: CGRect(x: 20, y: 0, width: 50, height: 60))

        editor.move(to: CGPoint(x: 0, y: 10))

        // Counted from the crop's corner.
        #expect(editor.eyedropper.sample?.pixel == PixelPoint(x: 0, y: 20))
        #expect(editor.eyedropper.sample?.color == blue)
        let magnified = try #require(editor.eyedropper.sample?.magnified)
        #expect(TestImages.pixel(of: magnified, x: 0, y: PixelSampler.nearbyRadius).alpha == 0)
    }

    @Test func aBlurThatCannotBeRenderedLeavesNothingToRead() {
        let editor = EyedropperHarness(
            patchRect: CGRect(x: 40, y: 40, width: 20, height: 20), renderBlur: { _ in nil }
        )
        editor.model.add(.blur(CGRect(x: 10, y: 10, width: 40, height: 40)))
        editor.model.tool = .eyedropper

        editor.move(to: CGPoint(x: 25, y: 25))

        #expect(editor.eyedropper.sample == nil)
        #expect(editor.eyedropper.isUnavailable)

        editor.model.undo()
        editor.move(to: CGPoint(x: 25, y: 25))
        #expect(editor.eyedropper.sample?.color == red)
        #expect(!editor.eyedropper.isUnavailable)
    }

    @Test func marksAddedOrTakenBackAreReadAnew() {
        let editor = EyedropperHarness()
        editor.click(at: CGPoint(x: 25, y: 25))
        editor.model.add(.redaction(CGRect(x: 20, y: 20, width: 10, height: 10)))
        editor.click(at: CGPoint(x: 25, y: 25))
        editor.controller.canvas.undo(nil)
        editor.click(at: CGPoint(x: 25, y: 25))

        #expect(editor.copied == ["#0000FF", "#000000", "#0000FF"])
    }

    // MARK: - Leaving the picture alone

    @Test func theExportHasNoTraceOfTheTool() throws {
        let editor = EyedropperHarness(patchRect: CGRect(x: 40, y: 40, width: 20, height: 20))
        editor.model.add(.redaction(CGRect(x: 70, y: 10, width: 10, height: 10)))
        let before = try editor.model.flattened().image.dataProvider?.data
        editor.mouse(.leftMouseDown, at: CGPoint(x: 10, y: 10))
        editor.mouse(.leftMouseDragged, at: CGPoint(x: 60, y: 40))
        #expect(!editor.overlay.loupe.isHidden)

        let after = try editor.model.flattened().image.dataProvider?.data

        #expect(before != nil)
        #expect(before == after)
        #expect(!editor.overlay.isDescendant(of: editor.controller.canvas))
    }

    /// ⌘C copies the picture, also in the middle of a drag. Letting go of
    /// the button must not put a colour on the clipboard instead.
    @Test func exportingDropsADragWithoutCopyingAColour() {
        let editor = EyedropperHarness()
        editor.mouse(.leftMouseDown, at: CGPoint(x: 10, y: 10))
        editor.mouse(.leftMouseDragged, at: CGPoint(x: 60, y: 40))

        editor.controller.canvas.finishEditing()
        editor.mouse(.leftMouseUp, at: CGPoint(x: 60, y: 40))
        editor.model.isExporting = true
        editor.click(at: CGPoint(x: 10, y: 10))
        editor.press(kVK_Return)

        #expect(editor.copied.isEmpty)
    }

    @Test func anotherToolPutsTheMagnifierAway() {
        let editor = EyedropperHarness()
        editor.move(to: CGPoint(x: 10, y: 10))
        #expect(!editor.overlay.loupe.isHidden)

        editor.model.tool = .arrow

        #expect(editor.overlay.loupe.isHidden)
        #expect(editor.eyedropper.sample == nil)
        editor.move(to: CGPoint(x: 12, y: 10))
        #expect(editor.eyedropper.sample == nil)
    }

    @Test func aFailedCopyIsNotConfirmed() {
        let editor = EyedropperHarness()
        editor.click(at: CGPoint(x: 10, y: 10))
        #expect(editor.eyedropper.justCopied != nil)
        editor.eyedropper.copyText = { _ in false }

        editor.click(at: CGPoint(x: 10, y: 10))

        #expect(editor.eyedropper.justCopied == nil)
    }

    @Test func theMouseGoesThroughTheOverlay() {
        let editor = EyedropperHarness()
        editor.move(to: CGPoint(x: 10, y: 10))

        #expect(editor.overlay.frame.size != .zero)
        #expect(editor.overlay.hitTest(CGPoint(x: editor.overlay.frame.midX, y: editor.overlay.frame.midY)) == nil)
    }

    @Test(arguments: [
        CGPoint(x: 5, y: 5), CGPoint(x: 795, y: 5), CGPoint(x: 5, y: 395), CGPoint(x: 795, y: 395),
        CGPoint(x: 400, y: 200),
    ])
    func theMagnifierStaysInViewAndBesideThePixel(point: CGPoint) {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 400)
        let pixel = CGRect(origin: point, size: CGSize(width: 1, height: 1))

        let frame = EyedropperOverlayView.loupeFrame(size: CGSize(width: 360, height: 140), beside: pixel, in: bounds)

        #expect(bounds.contains(frame))
        #expect(!frame.intersects(pixel))
    }

    /// The window is only measured once, with the arrow tool chosen.
    @Test func theToolbarFitsTheNarrowestWindow() throws {
        let editor = EyedropperHarness()
        editor.click(at: CGPoint(x: 10, y: 10))
        let toolbar = try #require(
            editor.controller.window.contentView?.subviews.compactMap { $0 as? NSHostingView<EditorToolbarView> }.first
        )

        for format in ColorFormat.allCases {
            editor.eyedropper.format = format
            #expect(toolbar.fittingSize.width <= editor.controller.window.contentMinSize.width)
        }
    }
}

// MARK: - Helpers

private func makeColorDefaults() -> UserDefaults {
    let name = "PashariTests.Eyedropper.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

/// A real editor window that is never shown. Copied colours are collected
/// here and the format is not saved, so the user's own are left alone.
@MainActor
private final class EyedropperHarness {
    let controller: AnnotationEditorWindowController
    private(set) var copied: [String] = []

    var model: EditorModel { controller.model }
    var eyedropper: Eyedropper { model.eyedropper }
    var overlay: EyedropperOverlayView { controller.canvas.eyedropper.overlay }

    /// 200 × 120 pixels of blue with a red patch.
    init(
        patchRect: CGRect = .zero,
        renderBlur: @escaping @MainActor (Screenshot) -> CGImage? = AnnotationRenderer.blurredImage(of:)
    ) {
        let image = TestImages.make(width: 200, height: 120, patchRect: patchRect)
        let model = EditorModel(
            screenshot: Screenshot(image: image, scale: 2, capturedAt: Date()),
            renderBlur: renderBlur,
            colorDefaults: makeColorDefaults()
        )
        controller = AnnotationEditorWindowController(model: model)
        controller.onClose = nil
        controller.window.layoutIfNeeded()
        eyedropper.copyText = { [weak self] in
            self?.copied.append($0)
            return true
        }
        model.tool = .eyedropper
    }

    func move(to point: CGPoint, modifiers: NSEvent.ModifierFlags = []) {
        mouse(.mouseMoved, at: point, modifiers: modifiers)
    }

    func click(at point: CGPoint, modifiers: NSEvent.ModifierFlags = []) {
        mouse(.leftMouseDown, at: point, modifiers: modifiers)
        mouse(.leftMouseUp, at: point, modifiers: modifiers)
    }

    func mouse(_ type: NSEvent.EventType, at point: CGPoint, modifiers: NSEvent.ModifierFlags = []) {
        let canvas = controller.canvas
        let event = NSEvent.mouseEvent(
            with: type,
            location: canvas.convert(point, to: nil),
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: controller.window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
        switch type {
        case .leftMouseDown: canvas.mouseDown(with: event)
        case .leftMouseDragged: canvas.mouseDragged(with: event)
        case .leftMouseUp: canvas.mouseUp(with: event)
        default: canvas.mouseMoved(with: event)
        }
    }

    func changeFlags(_ modifiers: NSEvent.ModifierFlags) {
        controller.canvas.flagsChanged(with: key(.flagsChanged, kVK_Option, modifiers, ""))
    }

    func press(_ keyCode: Int, _ modifiers: NSEvent.ModifierFlags = [], characters: String = "") {
        controller.canvas.keyDown(with: key(.keyDown, keyCode, modifiers, characters))
    }

    private func key(
        _ type: NSEvent.EventType, _ keyCode: Int, _ modifiers: NSEvent.ModifierFlags, _ characters: String
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: controller.window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: UInt16(keyCode)
        )!
    }
}
