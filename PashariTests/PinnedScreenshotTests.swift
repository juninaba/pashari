import AppKit
import ImageIO
import Testing

@testable import Pashari

@MainActor
@Suite(.takesTurnsOnTheScreen)
struct PinnedScreenshotTests {
    @Test func unpinReturnsTheSameUnsavedCaptureToTheThumbnails() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.makeCapture()
        let file = try await capture.fileURL()
        let panel = try fixture.show(capture)
        #expect(fixture.pins.hasPendingCaptures)
        #expect(panel.level == ThumbnailPanel.windowLevel)
        #expect(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(!panel.canBecomeKey && !panel.canBecomeMain)

        panel.onUnpin?()

        #expect(!panel.isVisible)
        #expect(fixture.pins.panels.isEmpty)
        let card = try #require(fixture.thumbnails.cards.first)
        #expect(card.previewView.fileURL?() == file)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test(arguments: [false, true])
    func copyAndSaveDeliverTheFullPNGAndKeepThePinVisible(save: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.makeCapture()
        let file = try await capture.file()
        let panel = try fixture.show(capture)

        if save { panel.onSave?() } else { panel.onCopy?() }
        try await waitFor { !fixture.pins.hasPendingCaptures }

        if save {
            #expect(try Data(contentsOf: fixture.output.appending(path: file.url.lastPathComponent)) == file.data)
        } else {
            #expect(fixture.pasteboard.data(forType: .png) == file.data)
        }
        #expect(panel.isVisible)
        #expect(fixture.pins.panels.count == 1)
        panel.onUnpin?()
        #expect(!fixture.thumbnails.hasPendingCaptures)
        try await waitFor { !FileManager.default.fileExists(atPath: file.url.path) }
    }

    @Test func aCutoutFloatsWithoutPaperAndKeepsTransparencyInTheCopiedAndSavedPNG() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let model = EditorModel(screenshot: fixture.screenshot)
        model.applyCutout(TestImages.make(
            width: 320, height: 200, background: .init(red: 0, green: 0, blue: 0, alpha: 0),
            patchRect: CGRect(x: 120, y: 50, width: 80, height: 100)
        ))
        let capture = PendingCapture(screenshot: try model.flattened(), storage: fixture.thumbnails.storage)
        let file = try await capture.fileURL()
        let reloaded = try await capture.screenshot()
        #expect(reloaded.isCutout)
        #expect(TestImages.pixel(of: reloaded.image, x: 0, y: 0).alpha == 0)
        #expect(TestImages.pixel(of: reloaded.image, x: 160, y: 100) == .red)
        let panel = try fixture.show(capture)
        let layer = try #require(panel.contentView?.layer)
        #expect((layer.backgroundColor?.alpha ?? 0) < 0.02 && layer.borderWidth == 0)

        // The first delivery marks the pin as delivered after the write finishes.
        panel.onSave?()
        try await waitFor { !fixture.pins.hasPendingCaptures }
        let saved = fixture.output.appending(path: file.lastPathComponent)
        let png = try Data(contentsOf: file)
        #expect(try Data(contentsOf: saved) == png)

        panel.onCopy?()
        try await waitFor { fixture.pasteboard.data(forType: .png) != nil }
        #expect(fixture.pasteboard.data(forType: .png) == png)
    }

    @Test(arguments: [false, true])
    func aSecondPinLeavesTheCutoutReachable(whileLoading: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let storage = fixture.thumbnails.storage
        let cutout = Screenshot(
            image: TestImages.make(
                width: 400, height: 200, background: .init(red: 0, green: 0, blue: 0, alpha: 0),
                patchRect: CGRect(x: 160, y: 40, width: 80, height: 30)
            ),
            scale: 1, capturedAt: Date(), isCutout: true
        )
        let first = PendingCapture(screenshot: cutout, storage: storage)
        let second = PendingCapture(
            screenshot: Screenshot(image: TestImages.make(width: 400, height: 200), scale: 1, capturedAt: Date()),
            storage: storage
        )
        _ = try await first.fileURL()
        _ = try await second.fileURL()

        let earlier = try fixture.show(first)
        let image = earlier.imageFrame
        func canReachSubject() -> Bool {
            for x in stride(from: 165, through: 235, by: 10) {
                for y in [45, 55, 65] {
                    let point = CGPoint(x: image.minX + CGFloat(x), y: image.maxY - CGFloat(y))
                    if NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == earlier.windowNumber {
                        return true
                    }
                }
            }
            return false
        }
        if !whileLoading { try await waitFor { canReachSubject() } }
        let later = try fixture.show(second)
        try await waitUntilOnScreen(later)
        #expect(!later.frame.intersects(earlier.toolbarFrame))

        if whileLoading {
            // The subject was unknown when the second pin was placed.
            try await waitFor { earlier.keepControlsVisible }
        } else {
            #expect(canReachSubject())
            earlier.contentView?.mouseEntered(with: try #require(NSEvent.enterExitEvent(
                with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: earlier.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
            )))
        }
        let unpin = try await visibleUnpinButton(in: earlier)
        _ = unpin.accessibilityPerformPress()
        #expect(fixture.pins.panels == [later])
    }

    @Test(arguments: [(0, 255), (1, 1), (1, 255), (8, 1)])
    func croppingAwayTheSubjectLeavesAReachableUnpinButton(overlap: Int, alpha: Int) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let model = EditorModel(screenshot: fixture.screenshot)
        // The 60 × 60 pixel crop can retain a sliver of Vision's soft mask.
        model.applyCutout(TestImages.make(
            width: 320, height: 200, background: .init(red: 0, green: 0, blue: 0, alpha: 0),
            patch: .init(red: 255, green: 0, blue: 0, alpha: UInt8(alpha)),
            patchRect: CGRect(x: 60 - overlap, y: 60 - overlap, width: 80, height: 100)
        ))
        model.crop(to: CGRect(x: 0, y: 0, width: 30, height: 30))
        try await fixture.pins.show(model.flattened())
        let panel = try #require(fixture.pins.panels.first)
        try await waitFor { panel.keepControlsVisible }
        let unpin = try await visibleUnpinButton(in: panel)
        _ = unpin.accessibilityPerformPress()
        #expect(fixture.pins.panels.isEmpty)
        #expect(fixture.thumbnails.hasPendingCaptures)
    }

    @Test func aMissingCutoutPreviewStillLetsTheUserUnpin() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let storage = fixture.thumbnails.storage
        let model = EditorModel(screenshot: fixture.screenshot)
        model.applyCutout(fixture.screenshot.image)
        let capture = PendingCapture(screenshot: try model.flattened(), storage: storage)
        let file = try await capture.fileURL()
        try FileManager.default.removeItem(at: file)
        var errors: [Error] = []
        let pins = PinnedScreenshotController(storage: storage, showError: { error, _ in errors.append(error) })
        var returned: PendingCapture?
        pins.onUnpin = { capture, _ in returned = capture }

        try #require(pins.show(capture))
        let panel = try #require(pins.panels.first)
        defer { panel.close() }
        try await waitFor { !errors.isEmpty }
        let unpin = try await visibleUnpinButton(in: panel)
        _ = unpin.accessibilityPerformPress()
        #expect(returned === capture)
        #expect(!pins.hasPendingCaptures)
        #expect(pins.panels.isEmpty)
    }

    @Test func transparentMarginsAndGapsPassClicksThroughEvenWhileHovering() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let context = try #require(CGContext(
            data: nil, width: 320, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(x: 40, y: 80, width: 60, height: 40))
        context.fill(CGRect(x: 220, y: 80, width: 60, height: 40))
        let model = EditorModel(screenshot: fixture.screenshot)
        model.applyCutout(try #require(context.makeImage()))
        try await fixture.pins.show(model.flattened())
        let panel = try #require(fixture.pins.panels.first)
        let content = try #require(panel.contentView)
        let originalSize = panel.imageFrame.size
        func hitsPin(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let frame = panel.imageFrame
            let point = CGPoint(
                x: frame.minX + x * frame.width / originalSize.width,
                y: frame.minY + y * frame.height / originalSize.height
            )
            return NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == panel.windowNumber
        }
        try await waitFor { hitsPin(35, 50) && hitsPin(125, 50) }
        #expect(!panel.keepControlsVisible)
        #expect(!hitsPin(10, 10))
        #expect(!hitsPin(80, 50))

        content.mouseEntered(with: try #require(NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
        )))
        _ = try await visibleUnpinButton(in: panel)
        #expect(!hitsPin(10, 10))
        #expect(!hitsPin(80, 50))
        #expect(hitsPin(35, 50))

        panel.makeZoomMenu().performActionForItem(at: 0)
        #expect(panel.imageFrame.width > originalSize.width)
        try await waitFor { hitsPin(35, 50) && hitsPin(125, 50) }
        #expect(!hitsPin(80, 50))
    }

    private func visibleUnpinButton(in panel: PinnedScreenshotPanel) async throws -> ThumbnailButton {
        let content = try #require(panel.contentView)
        content.layoutSubtreeIfNeeded()
        let unpin = try #require(content.subviews.compactMap { $0 as? ThumbnailButton }.last)
        let buttonCenter = panel.convertPoint(toScreen: CGPoint(x: unpin.frame.midX, y: unpin.frame.midY))
        try await waitFor {
            NSWindow.windowNumber(at: buttonCenter, belowWindowWithWindowNumber: 0) == panel.windowNumber
        }
        return unpin
    }

    @Test func aCompletedDropLeavesThePinAndTheReceiversFileInPlace() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.makeCapture()
        let file = try await capture.fileURL()
        let panel = try fixture.show(capture)
        #expect(panel.fileURL?() == file)

        panel.onDrop?()

        #expect(!fixture.pins.hasPendingCaptures)
        #expect(panel.isVisible)
        panel.onUnpin?()
        #expect(!fixture.thumbnails.hasPendingCaptures)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func annotateTakesTheFullScreenshotAndReturnsTheEditToTheThumbnails() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.makeCapture()
        let file = try await capture.fileURL()
        let panel = try fixture.show(capture)
        var input: Screenshot?
        var finish: ((Screenshot?) -> Void)?
        fixture.pins.onAnnotate = {
            input = $0
            finish = $1
        }

        panel.onAnnotate?()
        try await waitFor { input != nil }

        let source = try #require(input)
        #expect(source.image.width == 320 && source.image.height == 200)
        #expect(source.screenFrame?.maxY == panel.imageFrame.maxY)
        #expect(!panel.isVisible)
        #expect(!fixture.thumbnails.hasPendingCaptures)
        #expect(FileManager.default.fileExists(atPath: file.path))
        let edited = try #require(source.cropped(to: CGRect(x: 0, y: 0, width: 64, height: 32)))
        finish?(edited)

        let card = try #require(fixture.thumbnails.cards.first)
        try await waitFor { !FileManager.default.fileExists(atPath: file.path) }
        let editedURL = try #require(card.previewView.fileURL?())
        let imageSource = try #require(CGImageSourceCreateWithURL(editedURL as CFURL, nil))
        let png = try #require(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
        #expect(png.width == 128 && png.height == 64)
    }

    @Test func cancellingQuitBringsUnsavedPinsBackToTheFront() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let delegate = AppDelegate(thumbnailController: fixture.thumbnails, pinController: fixture.pins)
        var questions = 0
        delegate.confirmQuit = {
            questions += 1
            return false
        }
        let capture = fixture.makeCapture()
        _ = try await capture.fileURL()
        let panel = try fixture.show(capture)
        panel.orderOut(nil)

        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateCancel)
        #expect(questions == 1)
        #expect(panel.isVisible)
        panel.onUnpin?()
        fixture.thumbnails.cards.first?.onClose?()
        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateNow)
    }

    @Test func aDisplayChangeBringsAnOffScreenPinBack() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.makeCapture()
        _ = try await capture.fileURL()
        let panel = try fixture.show(capture)
        let screen = try #require(panel.screen)
        let outside = (NSScreen.screens.map { $0.frame.maxX }.max() ?? screen.frame.maxX) + 1000
        panel.setFrameOrigin(CGPoint(x: outside, y: screen.frame.minY))

        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)

        #expect(screen.visibleFrame.contains(panel.frame))
    }

    @Test func scrollingResizesAPinAndOptionScrollingAdjustsOpacityWithoutFocus() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.makeCapture()
        _ = try await capture.fileURL()
        let frontmostApp = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let panel = try fixture.show(capture)
        let content = try #require(panel.contentView)
        let startSize = panel.imageFrame.size
        let scroll = try #require(CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -3, wheel2: 0, wheel3: 0
        ))
        content.scrollWheel(with: try #require(NSEvent(cgEvent: scroll)))
        let resized = panel.imageFrame.size
        #expect(resized.width < startSize.width)
        #expect(abs(resized.width / resized.height - startSize.width / startSize.height) < 0.001)

        scroll.flags = .maskAlternate
        content.scrollWheel(with: try #require(NSEvent(cgEvent: scroll)))
        #expect(panel.alphaValue < 1)
        #expect(panel.imageFrame.size == resized)
        #expect(!panel.isKeyWindow)
        #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == frontmostApp)

        scroll.flags = []
        scroll.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 1)
        let momentum = try #require(NSEvent(cgEvent: scroll))
        try #require(!momentum.momentumPhase.isEmpty)
        content.scrollWheel(with: momentum)
        #expect(panel.imageFrame.size == resized)

        let pinnedFrame = panel.imageFrame
        panel.onUnpin?()
        #expect(capture.screenFrame == pinnedFrame)
    }

    @Test func zoomMenuResizesAroundTheImageCentreAndRestoresItsOriginalSize() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.makeCapture()
        _ = try await capture.fileURL()
        let panel = try fixture.show(capture)
        let original = panel.imageFrame
        let menu = panel.makeZoomMenu()
        #expect(menu.items.map(\.title) == [
            String(localized: "Zoom In"), String(localized: "Zoom Out"), String(localized: "Original Size"),
        ])
        #expect(menu.items.map(\.isEnabled) == [true, true, false])

        menu.performActionForItem(at: 0)
        #expect(panel.imageFrame.width > original.width)
        #expect(abs(panel.imageFrame.midX - original.midX) <= 1)
        #expect(abs(panel.imageFrame.midY - original.midY) <= 1)
        #expect(panel.makeZoomMenu().items[2].isEnabled)

        panel.makeZoomMenu().performActionForItem(at: 1)
        #expect(panel.imageFrame.size == original.size)
        panel.makeZoomMenu().performActionForItem(at: 1)
        #expect(panel.imageFrame.width < original.width)
        panel.makeZoomMenu().performActionForItem(at: 2)
        #expect(panel.imageFrame.size == original.size)
        #expect(!panel.isKeyWindow)
    }

    @Test func zoomingOutThenInDisablesOriginalSizeDespiteRounding() throws {
        let imageSize = CGSize(width: 192, height: 150)
        let placement = PinnedScreenshotLayout.initialPlacement(
            imageSize: imageSize, captureFrame: nil, visibleFrame: try #require(NSScreen.main?.visibleFrame)
        )
        let panel = PinnedScreenshotPanel(imageSize: imageSize, placement: placement)
        defer { panel.close() }

        panel.makeZoomMenu().performActionForItem(at: 1)
        #expect(panel.makeZoomMenu().items[2].isEnabled)
        panel.makeZoomMenu().performActionForItem(at: 0)
        #expect(panel.imageFrame.size == imageSize)
        #expect(!panel.makeZoomMenu().items[2].isEnabled)
    }

    @Test func originalSizeFitsAnOversizedPinToTheScreen() throws {
        let visibleFrame = try #require(NSScreen.main?.visibleFrame)
        let imageSize = CGSize(width: 100, height: visibleFrame.height * 2)
        let placement = PinnedScreenshotLayout.initialPlacement(
            imageSize: imageSize, captureFrame: nil, visibleFrame: visibleFrame
        )
        let panel = PinnedScreenshotPanel(imageSize: imageSize, placement: placement)
        defer { panel.close() }
        let menu = panel.makeZoomMenu()
        #expect(menu.items.map(\.isEnabled) == [false, true, false])

        menu.performActionForItem(at: 1)
        #expect(panel.imageFrame.height < placement.imageSize.height)
        panel.makeZoomMenu().performActionForItem(at: 2)
        #expect(panel.imageFrame.size == placement.imageSize)
    }

    @Test func aScrollCaptureHidesOverlappingPinsUntilItEnds() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let first = fixture.makeCapture()
        let second = fixture.makeCapture()
        _ = try await first.fileURL()
        _ = try await second.fileURL()
        let existing = try fixture.show(first)

        fixture.pins.showPins(avoiding: existing.frame)
        #expect(!existing.isVisible)
        let addedDuringCapture = try fixture.show(second)
        #expect(!addedDuringCapture.isVisible)
        #expect(fixture.pins.hasPendingCaptures)

        fixture.pins.showPins(avoiding: nil)
        #expect(existing.isVisible && addedDuringCapture.isVisible)
        #expect(existing.frame.origin != addedDuringCapture.frame.origin)
    }

    @Test func recordingKeepsPinsHiddenUntilItEnds() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let first = fixture.makeCapture()
        let second = fixture.makeCapture()
        _ = try await first.fileURL()
        _ = try await second.fileURL()
        let existing = try fixture.show(first)
        #expect(existing.isVisible)

        fixture.pins.isRecording = true
        let addedDuringRecording = try fixture.show(second)
        fixture.pins.showPendingPins()
        #expect(!existing.isVisible && !addedDuringRecording.isVisible)
        #expect(fixture.pins.hasPendingCaptures)

        fixture.pins.isRecording = false
        #expect(existing.isVisible && addedDuringRecording.isVisible)
    }

    @Test func pickingAWindowHidesPinsUntilItEnds() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.makeCapture()
        _ = try await capture.fileURL()
        let panel = try fixture.show(capture)
        #expect(panel.isVisible)

        // With no windows to pick, the selection waits until it is cancelled.
        let selection = Task { await WindowSelectionSession().run(with: []) == nil }
        try await waitFor { WindowSelectionSession.isActive }
        #expect(!panel.isVisible)

        OverlayPanel.cancelSelection()
        #expect(await selection.value)
        #expect(!WindowSelectionSession.isActive)
        #expect(panel.isVisible)
    }

    @Test func anInterruptedPinCanBeRecoveredAsAThumbnail() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let root = fixture.root.appending(path: "recovery")
        let file: URL
        do {
            let storage = CaptureStorage(rootDirectory: root)
            let pins = PinnedScreenshotController(storage: storage)
            let capture = PendingCapture(screenshot: fixture.screenshot, storage: storage)
            file = try await capture.fileURL()
            #expect(pins.show(capture))
            pins.panels.first?.close()
        }

        let next = CaptureStorage(rootDirectory: root)
        try next.withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(files.map { $0.resolvingSymlinksInPath() } == [file.resolvingSymlinksInPath()])
            try fixture.thumbnails.restore(files)
        }
        #expect(fixture.thumbnails.cards.first?.previewView.fileURL?()?.lastPathComponent == file.lastPathComponent)
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let pasteboard = NSPasteboard.withUniqueName()
        let thumbnails: ThumbnailController
        let pins: PinnedScreenshotController
        var output: URL { root.appending(path: "output") }
        let screenshot = Screenshot(image: TestImages.make(width: 320, height: 200), scale: 2, capturedAt: Date())

        init() throws {
            let storage = CaptureStorage(rootDirectory: root.appending(path: "pending"))
            let output = root.appending(path: "output")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            thumbnails = ThumbnailController(storage: storage)
            pins = PinnedScreenshotController(
                storage: storage, saveDirectory: { output },
                showError: { error, _ in Issue.record(error) }, pasteboard: pasteboard
            )
            pins.onUnpin = { [thumbnails] in thumbnails.show($0, onDisplay: $1) }
        }

        func makeCapture() -> PendingCapture {
            PendingCapture(screenshot: screenshot, storage: thumbnails.storage)
        }

        func show(_ capture: PendingCapture) throws -> PinnedScreenshotPanel {
            try #require(pins.show(capture))
            return try #require(pins.panels.last)
        }

        func cleanUp() {
            for panel in pins.panels { panel.onUnpin?() }
            while let card = thumbnails.cards.first { card.onClose?() }
            pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: root)
        }
    }
}
