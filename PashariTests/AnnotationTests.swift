import CoreGraphics
import Foundation
import Testing

@testable import Pashari

@MainActor
struct HistoryTests {
    @Test func undoAndRedoMoveBetweenStates() {
        var history = History("a")
        history.apply("b")
        history.apply("c")

        history.undo()
        #expect(history.current == "b")
        history.undo()
        #expect(history.current == "a")
        #expect(!history.canUndo)

        history.redo()
        #expect(history.current == "b")
        history.redo()
        #expect(history.current == "c")
        #expect(!history.canRedo)
    }

    @Test func aNewChangeDiscardsWhatCouldBeRedone() {
        var history = History("a")
        history.apply("b")
        history.undo()

        history.apply("c")

        #expect(!history.canRedo)
        history.undo()
        #expect(history.current == "a")
    }

    @Test func applyingTheSameStateIsNotAStep() {
        var history = History("a")

        history.apply("a")

        #expect(!history.canUndo)
    }

    @Test func undoAndRedoWithNothingToDoAreHarmless() {
        var history = History("a")

        history.undo()
        history.redo()

        #expect(history.current == "a")
    }
}

@MainActor
struct AnnotationDocumentTests {
    @Test func countersAreNumberedInOrder() {
        var document = AnnotationDocument()
        #expect(document.nextCounterNumber == 1)

        document.annotations.append(make(.counter(1, center: .zero)))
        document.annotations.append(make(.rectangle(CGRect(x: 0, y: 0, width: 5, height: 5))))
        document.annotations.append(make(.counter(2, center: .zero)))

        #expect(document.nextCounterNumber == 3)
    }

    @Test func emptyMeansNoAnnotationsAndNoCrop() {
        var document = AnnotationDocument()
        #expect(document.isEmpty)

        document.cropRect = CGRect(x: 0, y: 0, width: 10, height: 10)
        #expect(!document.isEmpty)
    }

    private func make(_ shape: Annotation.Shape) -> Annotation {
        Annotation(shape: shape, color: .red, size: .medium)
    }
}

@MainActor
struct AnnotationRendererTests {
    @Test func arrowHeadPointsBackAlongTheArrow() {
        let head = AnnotationRenderer.arrowHead(
            from: CGPoint(x: 0, y: 50),
            to: CGPoint(x: 100, y: 50),
            lineWidth: 4
        )

        #expect(head.base == CGPoint(x: 82, y: 50))
        #expect(head.left.x == 82)
        #expect(head.right.x == 82)
        #expect(abs((head.left.y - 50) + (head.right.y - 50)) < 0.0001)
        #expect(abs(abs(head.left.y - 50) - 8.1) < 0.0001)
    }

    @Test func arrowHeadIsNoLongerThanAShortArrow() {
        let head = AnnotationRenderer.arrowHead(
            from: CGPoint(x: 0, y: 0),
            to: CGPoint(x: 5, y: 0),
            lineWidth: 4
        )

        #expect(head.base == CGPoint(x: 0, y: 0))
    }

    @Test func flattenWithoutChangesKeepsTheImage() throws {
        let image = TestImages.make(
            width: 200,
            height: 120,
            patchRect: CGRect(x: 20, y: 10, width: 40, height: 20)
        )
        let screenshot = Screenshot(image: image, scale: 2, capturedAt: Date())

        let result = try AnnotationRenderer.flatten(
            screenshot,
            with: AnnotationDocument(),
            blurPatches: []
        )

        #expect(result.image.width == 200)
        #expect(result.image.height == 120)
        #expect(result.scale == 2)
        #expect(TestImages.pixel(of: result.image, x: 30, y: 15) == .red)
        #expect(TestImages.pixel(of: result.image, x: 30, y: 100) == .blue)
    }

    @Test func flattenDrawsAnnotationsAtFullResolution() throws {
        let screenshot = Screenshot(
            image: TestImages.make(width: 200, height: 120),
            scale: 2,
            capturedAt: Date()
        )
        var document = AnnotationDocument()
        document.annotations.append(
            Annotation(
                shape: .line(from: CGPoint(x: 10, y: 30), to: CGPoint(x: 90, y: 30)),
                color: .white,
                size: .large
            )
        )

        let result = try AnnotationRenderer.flatten(screenshot, with: document, blurPatches: [])

        let white = TestImages.RGBA(red: 255, green: 255, blue: 255, alpha: 255)
        #expect(TestImages.pixel(of: result.image, x: 100, y: 60) == white)
        #expect(TestImages.pixel(of: result.image, x: 100, y: 20) == .blue)
        #expect(TestImages.pixel(of: result.image, x: 100, y: 100) == .blue)
    }

    @Test func flattenAppliesTheCrop() throws {
        let image = TestImages.make(
            width: 200,
            height: 120,
            patchRect: CGRect(x: 20, y: 10, width: 40, height: 20)
        )
        let screenshot = Screenshot(image: image, scale: 2, capturedAt: Date())
        var document = AnnotationDocument()
        document.cropRect = CGRect(x: 10, y: 5, width: 20, height: 10)

        let result = try AnnotationRenderer.flatten(screenshot, with: document, blurPatches: [])

        #expect(result.image.width == 40)
        #expect(result.image.height == 20)
        #expect(TestImages.pixel(of: result.image, x: 0, y: 0) == .red)
        #expect(TestImages.pixel(of: result.image, x: 39, y: 19) == .red)
    }

    @Test func flattenCopiesThePixelsOfACropThatFallsBetweenThem() throws {
        let image = TestImages.make(
            width: 200,
            height: 120,
            patchRect: CGRect(x: 20, y: 10, width: 40, height: 20)
        )
        let screenshot = Screenshot(image: image, scale: 2, capturedAt: Date())
        var document = AnnotationDocument()
        document.cropRect = CGRect(x: 10.1, y: 5.1, width: 20, height: 10)

        let result = try AnnotationRenderer.flatten(screenshot, with: document, blurPatches: [])

        #expect(result.image.width == 40)
        #expect(result.image.height == 20)
        #expect(TestImages.pixel(of: result.image, x: 0, y: 0) == .red)
        #expect(TestImages.pixel(of: result.image, x: 39, y: 19) == .red)
    }

    @Test func flattenFailsRatherThanLeaveABlurOut() {
        let screenshot = Screenshot(
            image: TestImages.make(width: 200, height: 120),
            scale: 2,
            capturedAt: Date()
        )
        var document = AnnotationDocument()
        document.annotations.append(
            Annotation(shape: .blur(CGRect(x: 10, y: 10, width: 40, height: 20)), color: .red, size: .medium)
        )

        #expect(throws: CaptureError.self) {
            try AnnotationRenderer.flatten(screenshot, with: document, blurPatches: [])
        }
    }

    @Test func aRedactionCoversItsRectangleInOpaqueBlack() throws {
        let image = TestImages.make(
            width: 200,
            height: 120,
            patchRect: CGRect(x: 20, y: 10, width: 40, height: 20)
        )
        let screenshot = Screenshot(image: image, scale: 2, capturedAt: Date())
        var document = AnnotationDocument()
        document.annotations.append(
            Annotation(shape: .redaction(CGRect(x: 5, y: 3, width: 30, height: 15)), color: .white, size: .medium)
        )

        let result = try AnnotationRenderer.flatten(screenshot, with: document, blurPatches: [])

        let black = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 255)
        for (x, y) in [(10, 6), (69, 6), (10, 35), (69, 35), (40, 20)] {
            #expect(TestImages.pixel(of: result.image, x: x, y: y) == black)
        }
        for (x, y) in [(9, 20), (70, 20), (40, 5), (40, 36)] {
            #expect(TestImages.pixel(of: result.image, x: x, y: y) == .blue)
        }
    }

    private func blurPatches(for document: AnnotationDocument, of screenshot: Screenshot) -> [BlurPatch] {
        BlurPatch.rects(for: document.annotations).compactMap { BlurPatch.render($0, of: screenshot) }
    }

    @Test func aBlurDrawnOverARedactionLeavesItBlack() throws {
        let image = TestImages.make(
            width: 200,
            height: 120,
            patchRect: CGRect(x: 20, y: 10, width: 40, height: 20)
        )
        let screenshot = Screenshot(image: image, scale: 2, capturedAt: Date())
        let green = TestImages.RGBA(red: 0, green: 255, blue: 0, alpha: 255)
        let patch = BlurPatch(
            rect: CGRect(x: 0, y: 0, width: 100, height: 60),
            image: TestImages.make(width: 200, height: 120, background: green),
            imageRect: CGRect(x: 0, y: 0, width: 100, height: 60)
        )
        var document = AnnotationDocument()
        document.annotations = [
            Annotation(shape: .redaction(CGRect(x: 5, y: 3, width: 30, height: 15)), color: .red, size: .medium),
            Annotation(shape: .blur(CGRect(x: 20, y: 0, width: 60, height: 60)), color: .red, size: .medium),
        ]

        let result = try AnnotationRenderer.flatten(screenshot, with: document, blurPatches: [patch])

        let black = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 255)
        for (x, y) in [(40, 6), (50, 20), (69, 35), (20, 20)] {
            #expect(TestImages.pixel(of: result.image, x: x, y: y) == black)
        }
        for (x, y) in [(70, 20), (50, 5), (50, 36), (159, 119)] {
            #expect(TestImages.pixel(of: result.image, x: x, y: y) == green)
        }
        #expect(TestImages.pixel(of: result.image, x: 39, y: 50) == .blue)
        #expect(TestImages.pixel(of: result.image, x: 160, y: 50) == .blue)
    }

    @Test func aBlurOverOverlappingRedactionsLeavesThemBlack() throws {
        let image = TestImages.make(
            width: 200,
            height: 120,
            patchRect: CGRect(x: 20, y: 10, width: 40, height: 20)
        )
        let screenshot = Screenshot(image: image, scale: 2, capturedAt: Date())
        let green = TestImages.RGBA(red: 0, green: 255, blue: 0, alpha: 255)
        let patch = BlurPatch(
            rect: CGRect(x: 0, y: 0, width: 100, height: 60),
            image: TestImages.make(width: 200, height: 120, background: green),
            imageRect: CGRect(x: 0, y: 0, width: 100, height: 60)
        )
        var document = AnnotationDocument()
        document.annotations = [
            Annotation(shape: .redaction(CGRect(x: 5, y: 3, width: 20, height: 15)), color: .red, size: .medium),
            Annotation(shape: .redaction(CGRect(x: 15, y: 3, width: 20, height: 15)), color: .red, size: .medium),
            Annotation(shape: .blur(CGRect(x: 0, y: 0, width: 100, height: 60)), color: .red, size: .medium),
        ]

        let result = try AnnotationRenderer.flatten(screenshot, with: document, blurPatches: [patch])

        let black = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 255)
        for (x, y) in [(20, 20), (40, 20), (60, 20)] {
            #expect(TestImages.pixel(of: result.image, x: x, y: y) == black)
        }
        #expect(TestImages.pixel(of: result.image, x: 80, y: 20) == green)
    }

    @Test func aBlurWhollyInsideARedactionChangesNothing() throws {
        let image = TestImages.make(
            width: 200,
            height: 120,
            patchRect: CGRect(x: 20, y: 10, width: 40, height: 20)
        )
        let screenshot = Screenshot(image: image, scale: 2, capturedAt: Date())
        var document = AnnotationDocument()
        document.annotations = [
            Annotation(shape: .redaction(CGRect(x: 5, y: 3, width: 30, height: 15)), color: .red, size: .medium),
            Annotation(shape: .blur(CGRect(x: 15, y: 7, width: 10, height: 6)), color: .red, size: .medium),
        ]

        let patches = blurPatches(for: document, of: screenshot)
        let result = try AnnotationRenderer.flatten(screenshot, with: document, blurPatches: patches)

        let black = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 255)
        #expect(TestImages.pixel(of: result.image, x: 40, y: 20) == black)
        #expect(TestImages.pixel(of: result.image, x: 75, y: 20) == .blue)
    }

    @Test func blurChangesOnlyTheInsideOfItsRectangle() throws {
        let image = TestImages.make(
            width: 200,
            height: 120,
            patchRect: CGRect(x: 0, y: 0, width: 100, height: 120)
        )
        let screenshot = Screenshot(image: image, scale: 1, capturedAt: Date())
        var document = AnnotationDocument()
        document.annotations.append(
            Annotation(
                shape: .blur(CGRect(x: 80, y: 40, width: 40, height: 40)),
                color: .red,
                size: .medium
            )
        )

        let patches = blurPatches(for: document, of: screenshot)
        let result = try AnnotationRenderer.flatten(screenshot, with: document, blurPatches: patches)

        let mixed = TestImages.pixel(of: result.image, x: 100, y: 60)
        #expect(mixed.red > 40 && mixed.red < 215)
        #expect(mixed.blue > 40 && mixed.blue < 215)
        #expect(TestImages.pixel(of: result.image, x: 98, y: 10) == .red)
        #expect(TestImages.pixel(of: result.image, x: 102, y: 10) == .blue)
    }

    @Test func overlappingBlursReplaceTheColourOfATranslucentCutoutOnce() throws {
        let image = TestImages.make(
            width: 100, height: 60, background: .init(red: 0, green: 0, blue: 255, alpha: 128),
            patchRect: CGRect(x: 50, y: 0, width: 50, height: 60)
        )
        let screenshot = Screenshot(image: image, scale: 1, capturedAt: Date(), isCutout: true)
        let document = AnnotationDocument(annotations: [
            Annotation(shape: .redaction(CGRect(x: 59.5, y: 15, width: 10, height: 20)), color: .red, size: .medium),
            Annotation(shape: .blur(CGRect(x: 20, y: 10, width: 50, height: 30)), color: .red, size: .medium),
            Annotation(shape: .blur(CGRect(x: 40, y: 20.4, width: 40, height: 30)), color: .red, size: .medium),
        ])
        let patches = blurPatches(for: document, of: screenshot)
        let patch = try #require(patches.first)
        #expect(patches.count == 1)
        let result = try AnnotationRenderer.flatten(screenshot, with: document, blurPatches: patches)
        #expect(TestImages.pixel(of: result.image, x: 59, y: 25) == .init(red: 0, green: 0, blue: 0, alpha: 255))
        for y in [15, 20, 25, 45] {
            let expected = TestImages.pixel(of: patch.image, x: 49 - Int(patch.imageRect.minX), y: y - Int(patch.imageRect.minY))
            #expect(expected.alpha == 128)
            #expect(TestImages.pixel(of: result.image, x: 49, y: y) == expected)
        }
    }

    @Test func flattenReflectsResizedAndRestyledAnnotations() throws {
        let model = EditorModel(
            screenshot: Screenshot(
                image: TestImages.make(width: 200, height: 120),
                scale: 2,
                capturedAt: Date()
            )
        )
        model.color = .black
        model.size = .small
        model.add(.line(from: CGPoint(x: 10, y: 30), to: CGPoint(x: 40, y: 30)))
        model.tool = .select
        model.select(at: CGPoint(x: 25, y: 30))

        model.updateSelectedShape(.line(from: CGPoint(x: 10, y: 30), to: CGPoint(x: 90, y: 30)))
        model.chooseColor(.white)
        model.chooseSize(.large)

        let result = try model.flattened()

        let white = TestImages.RGBA(red: 255, green: 255, blue: 255, alpha: 255)
        #expect(TestImages.pixel(of: result.image, x: 160, y: 60) == white)
        #expect(TestImages.pixel(of: result.image, x: 160, y: 66) == white)
    }
}
