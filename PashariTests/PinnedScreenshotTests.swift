import AppKit
import ImageIO
import Testing

@testable import Pashari

@MainActor
@Suite(.takesTurnsOnTheScreen)
struct PinnedScreenshotTests {
    @Test func aCutoutPinLetsClicksThroughTheTransparentMargin() async throws {
        let screen = try #require(NSScreen.main)
        let size = CGSize(width: 180, height: 100)
        let placement = PinnedScreenshotLayout.initialPlacement(
            imageSize: size, captureFrame: nil, visibleFrame: screen.visibleFrame
        )
        let panel = PinnedScreenshotPanel(imageSize: size, placement: placement, isCutout: true)
        defer { panel.close() }
        panel.orderFrontRegardless()
        panel.show(TestImages.make(
            width: 180, height: 100, background: .init(red: 0, green: 0, blue: 0, alpha: 0),
            patchRect: CGRect(x: 80, y: 40, width: 20, height: 20)
        ))

        func hitsPin(_ point: CGPoint) -> Bool {
            NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == panel.windowNumber
        }
        let frame = panel.imageFrame
        try await waitFor { hitsPin(CGPoint(x: frame.midX, y: frame.midY)) }
        #expect(!hitsPin(CGPoint(x: frame.minX + 10, y: frame.minY + 10)))
        #expect(!hitsPin(CGPoint(x: frame.maxX - 10, y: frame.maxY - 10)))
    }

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

    @Test func unpinningAllReturnsOnlyUnsavedCapturesToTheThumbnails() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        var opened = 0
        fixture.pins.onAnnotate = { _, _ in opened += 1 }
        let older = fixture.makeCapture()
        let newer = fixture.makeCapture()
        let olderFile = try await older.fileURL()
        let newerFile = try await newer.fileURL()
        _ = try fixture.show(older)
        try fixture.show(fixture.makeCapture()).onDrop?()
        try fixture.show(fixture.makeCapture()).onCopy?()
        try fixture.show(fixture.makeCapture()).onAnnotate?()
        _ = try fixture.show(newer)

        fixture.pins.unpinAll()

        // The copy and the editor finish with their pins first.
        #expect(fixture.pins.panels.count == 2)
        try await waitFor { fixture.pins.panels.isEmpty }
        #expect(opened == 1)
        #expect(fixture.pasteboard.data(forType: .png) != nil)
        #expect(fixture.thumbnails.cards.map { $0.previewView.fileURL?() } == [newerFile, olderFile])
    }

    @Test func unpinningAllKeepsACaptureWhoseCopyWasGivenUp() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let panel = try fixture.show(fixture.makeCapture())

        panel.onCopy?()
        #expect(Clipboard.copy(text: "Newer", to: fixture.pasteboard))
        fixture.pins.unpinAll()
        try await waitFor { fixture.pins.panels.isEmpty }

        #expect(fixture.thumbnails.pendingCount == 1)
    }

    @Test func cancellingTheChoiceOfAFolderKeepsThePinToSaveAgain() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.makeCapture()
        let file = try await capture.file()
        let panel = try fixture.show(capture)

        fixture.folder.url = nil
        panel.onSave?()
        #expect(fixture.pins.hasPendingCaptures)
        #expect(FileManager.default.fileExists(atPath: file.url.path))

        fixture.folder.url = fixture.output
        panel.onSave?()
        try await waitFor { !fixture.pins.hasPendingCaptures }
        #expect(try Data(contentsOf: fixture.output.appending(path: file.url.lastPathComponent)) == file.data)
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

    @Test func aCopyDoesNotOverwriteWhatAnotherAppCopiedMeanwhile() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.makeCapture()
        let panel = try fixture.show(capture)

        panel.onCopy?()
        #expect(Clipboard.copy(text: "Newer", to: fixture.pasteboard))
        try await waitFor {
            panel.onUnpin?()
            return fixture.pins.panels.isEmpty
        }

        #expect(fixture.pasteboard.string(forType: .string) == "Newer")
        #expect(fixture.thumbnails.hasPendingCaptures)
        #expect(FileManager.default.fileExists(atPath: try await capture.fileURL().path))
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

    /// The save folder, or nil for a user who cancels choosing one.
    private final class Folder {
        var url: URL?

        init(url: URL) { self.url = url }
    }

    private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let pasteboard = NSPasteboard.withUniqueName()
        let thumbnails: ThumbnailController
        let pins: PinnedScreenshotController
        let folder: Folder
        var output: URL { root.appending(path: "output") }
        let screenshot = Screenshot(image: TestImages.make(width: 320, height: 200), scale: 2, capturedAt: Date())

        init() throws {
            let storage = CaptureStorage(rootDirectory: root.appending(path: "pending"))
            let output = root.appending(path: "output")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            thumbnails = ThumbnailController(storage: storage)
            let folder = Folder(url: output)
            self.folder = folder
            pins = PinnedScreenshotController(
                storage: storage, saveDirectory: { folder.url },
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
