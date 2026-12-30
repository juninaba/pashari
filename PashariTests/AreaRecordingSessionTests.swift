import AppKit
import Carbon.HIToolbox
import Testing

@testable import Pashari

@MainActor
struct RecordingControlPanelTests {
    @Test func whileTheFrameIsAdjustedTheBarShowsItsSizeFormatAudioTogglesCancelAndRecord() {
        let bar = RecordingControlPanel()

        bar.show(.adjusting(CGSize(width: 1280, height: 720)))

        #expect(visibleTexts(in: bar.contentView) == ["1280 × 720"])
        #expect(visibleButtons(in: bar.contentView) == [
            "MP4", "GIF", String(localized: "Cancel"), String(localized: "Record"),
        ])
        #expect(!bar.formatControl.isHidden)
        #expect(bar.formatControl.selectedFormat == .mp4)
        #expect(!bar.systemAudioButton.isHidden)
        #expect(!bar.microphoneButton.isHidden)
        #expect(!bar.systemAudioButton.isActive)
        #expect(!bar.microphoneButton.isActive)
    }

    @Test func formatSwitchDisablesAudioTogglesForGIFAndRestoresThemForMP4() {
        let bar = RecordingControlPanel()
        var selected: [RecordingFormat] = []
        bar.onSelectFormat = { selected.append($0) }
        bar.show(.adjusting(CGSize(width: 800, height: 600)))
        bar.audio = RecordingAudio(systemAudio: true, microphone: true)

        bar.formatControl.gifButton.performClick(nil)
        #expect(selected == [.gif])

        bar.format = .gif
        #expect(bar.formatControl.selectedFormat == .gif)
        #expect(bar.formatControl.gifButton.isSelected)
        #expect(!bar.formatControl.mp4Button.isSelected)
        #expect(!bar.systemAudioButton.isEnabled)
        #expect(!bar.microphoneButton.isEnabled)
        #expect(!bar.systemAudioButton.isActive)
        #expect(!bar.microphoneButton.isActive)

        bar.formatControl.mp4Button.performClick(nil)
        #expect(selected == [.gif, .mp4])

        bar.format = .mp4
        #expect(bar.systemAudioButton.isEnabled)
        #expect(bar.microphoneButton.isEnabled)
        #expect(bar.systemAudioButton.isActive)
        #expect(bar.microphoneButton.isActive)

        bar.disableButtons()
        #expect(!bar.formatControl.isEnabled)
        #expect(!bar.formatControl.mp4Button.isEnabled)
        #expect(!bar.formatControl.gifButton.isEnabled)

        bar.show(.recording(elapsed: 1, bytes: 100))
        #expect(bar.formatControl.isHidden)
    }

    @Test func thePointerIsAHandOnlyOverButtonsThatCanBeClicked() {
        let bar = RecordingControlPanel()
        bar.show(.adjusting(CGSize(width: 800, height: 600)))
        bar.contentView?.layoutSubtreeIfNeeded()

        func cursor(over view: NSView) -> NSCursor? {
            let center = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            return bar.cursor(at: bar.convertPoint(toScreen: center))
        }

        let formats = [bar.formatControl.mp4Button, bar.formatControl.gifButton]
        let audioToggles = [bar.systemAudioButton, bar.microphoneButton]
        for button in (formats as [NSView]) + (audioToggles as [NSView]) {
            #expect(cursor(over: button) === NSCursor.overlayPointingHand)
        }
        #expect(bar.cursor(at: CGPoint(x: bar.frame.minX + 2, y: bar.frame.midY)) === NSCursor.overlayArrow)
        #expect(bar.cursor(at: CGPoint(x: bar.frame.maxX + 2, y: bar.frame.midY)) == nil)

        bar.format = .gif
        for button in formats {
            #expect(cursor(over: button) === NSCursor.overlayPointingHand)
        }
        for button in audioToggles {
            #expect(cursor(over: button) === NSCursor.overlayArrow)
        }
    }

    @Test func audioTogglesUpdateAppearanceInvokeHandlersAndHideWhileRecording() {
        let bar = RecordingControlPanel()
        var systemToggles = 0
        var micToggles = 0
        bar.onToggleSystemAudio = { systemToggles += 1 }
        bar.onToggleMicrophone = { micToggles += 1 }

        bar.show(.adjusting(CGSize(width: 800, height: 600)))
        bar.audio = RecordingAudio(systemAudio: true, microphone: false)
        #expect(bar.systemAudioButton.isActive)
        #expect(!bar.microphoneButton.isActive)
        #expect(bar.systemAudioButton.state == .on)
        #expect(bar.microphoneButton.state == .off)

        bar.systemAudioButton.performClick(nil)
        bar.microphoneButton.performClick(nil)
        #expect(systemToggles == 1)
        #expect(micToggles == 1)

        bar.disableButtons()
        #expect(!bar.systemAudioButton.isEnabled)
        #expect(!bar.microphoneButton.isEnabled)

        bar.show(.recording(elapsed: 1, bytes: 100))
        #expect(bar.systemAudioButton.isHidden)
        #expect(bar.microphoneButton.isHidden)
    }

    @Test func whileRecordingTheBarShowsTheTimeAndSizeAndOnlyStop() {
        let bar = RecordingControlPanel()

        bar.show(.preparing)
        #expect(visibleTexts(in: bar.contentView).filter { !$0.isEmpty } == [String(localized: "Getting ready…")])

        bar.show(.recording(elapsed: 12.6, bytes: 3_400_000))
        let texts = visibleTexts(in: bar.contentView)
        #expect(texts.first == "0:12 / 5:00")
        #expect(texts.count == 2)
        #expect(visibleButtons(in: bar.contentView) == [String(localized: "Stop")])
    }

    @Test func theBarKeepsItsSizeFromGettingReadyToTheEnd() {
        let bar = RecordingControlPanel()

        bar.show(.preparing)
        let size = bar.frame.size
        bar.show(.recording(elapsed: 0, bytes: 0))
        #expect(bar.frame.size == size)
        bar.show(.recording(elapsed: 299, bytes: 987_654_321))

        #expect(bar.frame.size == size)
    }

    @Test func recordHasItsTitleInLineWithCancelAndItsDotOnTheTitle() throws {
        let bar = RecordingControlPanel()
        bar.show(.adjusting(CGSize(width: 1280, height: 720)))
        let cancel = try #require(button(titled: String(localized: "Cancel"), in: bar.contentView))
        let record = try #require(button(titled: String(localized: "Record"), in: bar.contentView))
        let recordCell = try #require(record.cell)

        let cancelTitle = try middleOfInk(of: cancel, inColumnsOf: try #require(cancel.cell).titleRect(forBounds: cancel.bounds))
        let recordTitle = try middleOfInk(of: record, inColumnsOf: recordCell.titleRect(forBounds: record.bounds))
        let recordDot = try middleOfInk(of: record, inColumnsOf: recordCell.imageRect(forBounds: record.bounds))

        #expect(abs(recordTitle - cancelTitle) <= 0.75)
        #expect(abs(recordDot - recordTitle) <= 0.75)
    }

    @Test func theBarNeverTakesTheKeyboard() {
        #expect(!RecordingControlPanel().canBecomeKey)
    }

    @Test func timesAreInMinutesAndSeconds() {
        #expect(RecordingControlPanel.time(0) == "0:00")
        #expect(RecordingControlPanel.time(12.9) == "0:12")
        #expect(RecordingControlPanel.time(299.99) == "4:59")
        #expect(RecordingControlPanel.time(300) == "5:00")
    }
}

@MainActor
@Suite(
    .serialized,
    .enabled(if: CGPreflightScreenCaptureAccess(), "needs the Screen Recording permission"),
    .takesTurnsOnTheScreen
)
struct AreaRecordingSessionTests {
    @Test func theAreaRecordedLastIsRecordedAgainWithTwoPressesOfTheHotkey() async throws {
        let page = try await ColorPage.show(.pageBlue)
        defer { page.close() }
        _ = try await page.listedContent()
        let storage = try TestStorage()
        defer { storage.remove() }
        let displayID = try #require(page.window.screen?.displayID)
        var remembered: CGRect?
        let session = AreaRecordingSession(
            storage: storage.storage,
            remembered: (displayID, page.area),
            rememberArea: { remembered = $0.rect },
            readFormat: { .mp4 },
            readAudio: { .none }
        )
        var changes: [Bool] = []
        session.onRecordingChange = { changes.append($0) }
        let run = Task { try await session.run() }

        let view = try await waitForTheFrameOverlay()
        #expect(view.frameRect == page.area)
        session.advance()
        let bar = try await waitForTheBar { if case .recording = $0 { true } else { false } }
        #expect(!bar.isKeyWindow)
        #expect(NSApp.windows.compactMap { $0 as? OverlayPanel }.allSatisfy { !$0.isKeyWindow })
        page.fill(.pageRed)
        try await Task.sleep(for: .milliseconds(500))
        session.advance()
        let recording = try #require(try await run.value)

        #expect(remembered == page.area)
        #expect(changes == [true, false])
        #expect(recording.pointSize == page.area.size)
        #expect(recording.duration > 0.4)
        #expect(recording.url.pathExtension == "mp4")
        #expect(recording.url.path.hasPrefix(storage.storage.directory.path))
        #expect(page.isShowing(.pageRed, in: try await TestVideos.image(in: recording.url, at: recording.duration - 0.05)))
        #expect(!NSApp.windows.contains { ($0 is RecordingControlPanel || $0 is OverlayPanel) && $0.isVisible })
    }

    @Test func escapeWhileTheFrameIsAdjustedCancels() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let session = AreaRecordingSession(
            storage: storage.storage,
            remembered: nil,
            rememberArea: { _ in Issue.record("A cancelled recording was remembered") },
            readFormat: { .mp4 },
            readAudio: { .none }
        )
        let run = Task { try await session.run() }

        let view = try await waitForTheFrameOverlay()
        #expect(view.frameRect == nil)
        view.keyDown(with: try #require(escape(in: view.window)))

        #expect(try await run.value == nil)
        #expect(!NSApp.windows.contains { ($0 is RecordingControlPanel || $0 is OverlayPanel) && $0.isVisible })
    }

    @Test func aDialogThatOpensWhileRecordingKeepsWhatWasRecorded() async throws {
        let page = try await ColorPage.show(.pageBlue)
        defer { page.close() }
        _ = try await page.listedContent()
        let storage = try TestStorage()
        defer { storage.remove() }
        let displayID = try #require(page.window.screen?.displayID)
        let session = AreaRecordingSession(
            storage: storage.storage,
            remembered: (displayID, page.area),
            rememberArea: { _ in },
            readFormat: { .mp4 },
            readAudio: { .none }
        )
        let run = Task { try await session.run() }

        _ = try await waitForTheFrameOverlay()
        session.advance()
        _ = try await waitForTheBar { if case .recording = $0 { true } else { false } }
        try await Task.sleep(for: .milliseconds(200))
        OverlayPanel.cancelSelection()

        let recording = try #require(try await run.value)
        #expect(FileManager.default.fileExists(atPath: recording.url.path))
    }

    @Test func aDialogEndsTheRecordingWhenItOpensNotWhenItCloses() async throws {
        let page = try await ColorPage.show(.pageBlue)
        defer { page.close() }
        _ = try await page.listedContent()
        let storage = try TestStorage()
        defer { storage.remove() }
        let displayID = try #require(page.window.screen?.displayID)
        let session = AreaRecordingSession(
            storage: storage.storage,
            remembered: (displayID, page.area),
            rememberArea: { _ in },
            readFormat: { .mp4 },
            readAudio: { .none }
        )
        let run = Task { try await session.run() }

        _ = try await waitForTheFrameOverlay()
        session.advance()
        _ = try await waitForTheBar { if case .recording = $0 { true } else { false } }
        try await Task.sleep(for: .milliseconds(500))
        OverlayPanel.cancelSelection()
        usleep(1_500_000)

        let recording = try #require(try await run.value)
        #expect(recording.duration < 1.2, "\(recording.duration) s recorded")
    }

    @Test func aDialogThatOpensWhileRecordingStartsLeavesNothingRecorded() async throws {
        let page = try await ColorPage.show(.pageBlue)
        defer { page.close() }
        _ = try await page.listedContent()
        let storage = try TestStorage()
        defer { storage.remove() }
        let displayID = try #require(page.window.screen?.displayID)
        let session = AreaRecordingSession(
            storage: storage.storage,
            remembered: (displayID, page.area),
            rememberArea: { _ in },
            readFormat: { .mp4 },
            readAudio: { .none }
        )
        let run = Task { try await session.run() }

        _ = try await waitForTheFrameOverlay()
        session.advance()
        _ = try await waitForTheBar { $0 == .preparing }
        OverlayPanel.cancelSelection()

        let recording = try await run.value
        #expect((recording?.duration ?? 0) < 0.3, "\(recording?.duration ?? 0) s recorded")
    }

    @Test func theHotkeyShowsTheFrameThenRecordsThenStops() async throws {
        let page = try await ColorPage.show(.pageBlue)
        defer { page.close() }
        _ = try await page.listedContent()
        let storage = try TestStorage()
        defer { storage.remove() }
        let thumbnails = ThumbnailController(storage: storage.storage)
        defer {
            while let card = thumbnails.cards.first { card.onClose?() }
        }
        let displayID = try #require(page.window.screen?.displayID)
        let coordinator = CaptureCoordinator(
            thumbnailController: thumbnails,
            ensurePermission: { true },
            makeRecordingSession: { storage in
                AreaRecordingSession(
                    storage: storage,
                    remembered: (displayID, page.area),
                    rememberArea: { _ in },
                    readFormat: { .mp4 },
                    readAudio: { .none }
                )
            }
        )
        var changes: [Bool] = []
        coordinator.onRecordingChange = { changes.append($0) }

        let run = try #require(coordinator.recordArea())
        _ = try await waitForTheFrameOverlay()
        #expect(changes.isEmpty)
        coordinator.recordArea()
        _ = try await waitForTheBar { if case .recording = $0 { true } else { false } }
        #expect(changes == [true])
        #expect(coordinator.canRecordArea)
        #expect(!coordinator.canCapture)
        #expect(coordinator.run { nil } == nil)
        try await Task.sleep(for: .milliseconds(300))
        coordinator.recordArea()
        await run.value

        #expect(changes == [true, false])
        #expect(thumbnails.pendingCount == 1)
        #expect(thumbnails.cards.first?.duration != nil)
    }
}

@MainActor
@Suite(.takesTurnsOnTheScreen)
struct RecordingAreaOverlayTests {
    @Test func dragsOnTheOverlayDrawMoveAndResizeTheFrameAndTheBarFollows() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let session = AreaRecordingSession(
            storage: storage.storage,
            remembered: nil,
            rememberArea: { _ in },
            readFormat: { .mp4 },
            readAudio: { .none }
        )
        let run = Task { try await session.run() }
        let view = try await waitForTheFrameOverlay()
        let window = try #require(view.window)
        func drag(from start: CGPoint, to end: CGPoint) throws {
            for (type, point) in [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type,
                    location: view.convert(point, to: nil),
                    modifierFlags: [],
                    timestamp: 0,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: 1
                ))
                switch type {
                case .leftMouseDown: view.mouseDown(with: event)
                case .leftMouseDragged: view.mouseDragged(with: event)
                default: view.mouseUp(with: event)
                }
            }
        }

        try drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 400, y: 300))
        #expect(view.frameRect == CGRect(x: 100, y: 100, width: 300, height: 200))
        let bar = try await waitForTheBar { $0 == .adjusting(CGSize(width: 300, height: 200)) }
        let frameOnScreen = window.convertToScreen(view.convert(CGRect(x: 100, y: 100, width: 300, height: 200), to: nil))
        #expect(bar.frame.maxY <= frameOnScreen.minY)

        try drag(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 250, y: 230))
        #expect(view.frameRect == CGRect(x: 150, y: 130, width: 300, height: 200))

        try drag(from: CGPoint(x: 450, y: 330), to: CGPoint(x: 500, y: 400))
        #expect(view.frameRect == CGRect(x: 150, y: 130, width: 350, height: 270))
        _ = try await waitForTheBar { $0 == .adjusting(CGSize(width: 350, height: 270)) }

        view.keyDown(with: try #require(escape(in: window)))
        #expect(try await run.value == nil)
    }

    @Test func togglingAudioOnTheBarRemembersTheChoiceAndHandlesMicrophonePermission() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let screen = try #require(NSScreen.main)
        let displayID = try #require(screen.displayID)
        final class FakeAudioStore {
            var audio = RecordingAudio.none
            var systemUpdates: [Bool] = []
            var microphoneUpdates: [Bool] = []
        }
        let store = FakeAudioStore()
        var requests = 0
        let session = AreaRecordingSession(
            storage: storage.storage,
            remembered: (displayID, CGRect(x: 200, y: 200, width: 400, height: 300)),
            rememberArea: { _ in },
            readFormat: { .mp4 },
            readAudio: { store.audio },
            setSystemAudio: {
                store.audio.systemAudio = $0
                store.systemUpdates.append($0)
            },
            setMicrophone: {
                store.audio.microphone = $0
                store.microphoneUpdates.append($0)
            },
            microphoneAuthorizationStatus: { .notDetermined },
            requestMicrophoneAccess: {
                requests += 1
                #expect(!NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible })
                return true
            },
            showMicrophoneDeniedAlert: { false }
        )
        let run = Task { try await session.run() }
        let view = try await waitForTheFrameOverlay()
        let bar = try await waitForTheBar { if case .adjusting = $0 { true } else { false } }

        bar.systemAudioButton.performClick(nil)
        #expect(bar.audio == RecordingAudio(systemAudio: true, microphone: false))

        bar.microphoneButton.performClick(nil)
        for _ in 0..<100 where !bar.audio.microphone {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(requests == 1)
        #expect(bar.audio == RecordingAudio(systemAudio: true, microphone: true))
        #expect(store.systemUpdates == [true])
        #expect(store.microphoneUpdates == [true])
        #expect(bar.isVisible)
        #expect(NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible })

        view.keyDown(with: try #require(escape(in: view.window)))
        #expect(try await run.value == nil)
    }

    @Test func togglingMicrophoneDoesNotOverwriteAConcurrentSettingsChangeToSystemAudio() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let screen = try #require(NSScreen.main)
        let displayID = try #require(screen.displayID)
        final class FakeAudioStore {
            var audio = RecordingAudio.none
            var systemUpdates: [Bool] = []
            var microphoneUpdates: [Bool] = []
        }
        let store = FakeAudioStore()
        let session = AreaRecordingSession(
            storage: storage.storage,
            remembered: (displayID, CGRect(x: 200, y: 200, width: 400, height: 300)),
            rememberArea: { _ in },
            readFormat: { .mp4 },
            readAudio: { store.audio },
            setSystemAudio: {
                store.audio.systemAudio = $0
                store.systemUpdates.append($0)
            },
            setMicrophone: {
                store.audio.microphone = $0
                store.microphoneUpdates.append($0)
            },
            microphoneAuthorizationStatus: { .notDetermined },
            requestMicrophoneAccess: {
                store.audio.systemAudio = true
                NotificationCenter.default.post(name: Preferences.recordingAudioDidChangeNotification, object: nil)
                return true
            },
            showMicrophoneDeniedAlert: { false }
        )
        let run = Task { try await session.run() }
        let view = try await waitForTheFrameOverlay()
        let bar = try await waitForTheBar { if case .adjusting = $0 { true } else { false } }

        bar.microphoneButton.performClick(nil)
        for _ in 0..<100 where !bar.audio.microphone {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(store.audio == RecordingAudio(systemAudio: true, microphone: true))
        #expect(bar.audio == RecordingAudio(systemAudio: true, microphone: true))
        #expect(store.systemUpdates.isEmpty)
        #expect(store.microphoneUpdates == [true])

        view.keyDown(with: try #require(escape(in: view.window)))
        #expect(try await run.value == nil)
    }

    @Test func deniedMicrophoneToggleCanRestoreSelectionOrCancelForSystemSettings() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let screen = try #require(NSScreen.main)
        let displayID = try #require(screen.displayID)

        do {
            final class AlertDecision {
                var openSettings = false
            }
            let decision = AlertDecision()
            let session = AreaRecordingSession(
                storage: storage.storage,
                remembered: (displayID, CGRect(x: 200, y: 200, width: 400, height: 300)),
                rememberArea: { _ in },
                readFormat: { .mp4 },
                readAudio: { .none },
                setSystemAudio: { _ in Issue.record("Denied mic should not save system audio") },
                setMicrophone: { _ in Issue.record("Denied mic should not save microphone") },
                microphoneAuthorizationStatus: { .denied },
                showMicrophoneDeniedAlert: {
                    #expect(!NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible })
                    return decision.openSettings
                }
            )
            let run = Task { try await session.run() }
            let view = try await waitForTheFrameOverlay()
            let bar = try await waitForTheBar { if case .adjusting = $0 { true } else { false } }

            bar.microphoneButton.performClick(nil)
            #expect(!bar.audio.microphone)
            #expect(bar.isVisible)
            #expect(NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible })

            decision.openSettings = true
            bar.microphoneButton.performClick(nil)
            #expect(try await run.value == nil)
            #expect(!bar.isVisible)
            #expect(!NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible })
            _ = view
        }
    }

    @Test func onlyTheAreaItemWorksWhileTheAreaIsChosenAndNoneWhileTheMicrophoneIsAskedFor() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let displayID = try #require(NSScreen.main?.displayID)
        var shownInTheMenu = false
        var shownWhileAsking: Bool?
        var coordinator: CaptureCoordinator!
        defer { coordinator = nil }
        coordinator = CaptureCoordinator(
            thumbnailController: ThumbnailController(storage: storage.storage),
            ensurePermission: { true },
            makeRecordingSession: { storage in
                AreaRecordingSession(
                    storage: storage,
                    remembered: (displayID, CGRect(x: 200, y: 200, width: 400, height: 300)),
                    rememberArea: { _ in },
                    readFormat: { .mp4 },
                    readAudio: { RecordingAudio(systemAudio: false, microphone: true) },
                    resolveMicrophonePermission: {
                        shownWhileAsking = shownInTheMenu
                        return .cancel
                    }
                )
            }
        )

        coordinator.onActivityChange = { shownInTheMenu = coordinator.canRecordArea }

        let run = try #require(coordinator.recordArea())
        #expect(!shownInTheMenu)
        _ = try await waitForTheFrameOverlay()
        #expect(shownInTheMenu)
        #expect(!coordinator.canRecordWindow)
        #expect(!coordinator.canRecordFullscreen)
        #expect(!coordinator.canCapture)

        coordinator.recordArea()
        await run.value
        #expect(shownWhileAsking == false)
        #expect(coordinator.canCapture)
    }

    @Test func cancellingMicrophoneResolutionBeforeAreaRecordingHidesTheBarBeforePrompting() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let screen = try #require(NSScreen.main)
        let displayID = try #require(screen.displayID)
        var barWasHiddenDuringResolution = false
        let session = AreaRecordingSession(
            storage: storage.storage,
            remembered: (displayID, CGRect(x: 200, y: 200, width: 400, height: 300)),
            rememberArea: { _ in Issue.record("Cancelled recording should not remember area") },
            readFormat: { .mp4 },
            readAudio: { RecordingAudio(systemAudio: false, microphone: true) },
            setSystemAudio: { _ in },
            setMicrophone: { _ in },
            resolveMicrophonePermission: {
                barWasHiddenDuringResolution = !NSApp.windows.contains { $0 is RecordingControlPanel && $0.isVisible }
                return .cancel
            }
        )
        let run = Task { try await session.run() }
        _ = try await waitForTheFrameOverlay()
        let bar = try await waitForTheBar { if case .adjusting = $0 { true } else { false } }

        session.advance()
        #expect(try await run.value == nil)
        #expect(barWasHiddenDuringResolution)
        #expect(!bar.isVisible)
        #expect(!NSApp.windows.contains { ($0 is RecordingControlPanel || $0 is OverlayPanel) && $0.isVisible })
    }

    @Test func switchingFormatOnTheBarRemembersTheChoiceAndSyncsWithPreferences() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let screen = try #require(NSScreen.main)
        let displayID = try #require(screen.displayID)
        final class FakeFormatStore {
            var format: RecordingFormat = .mp4
            var updates: [RecordingFormat] = []
        }
        let store = FakeFormatStore()
        let session = AreaRecordingSession(
            storage: storage.storage,
            remembered: (displayID, CGRect(x: 200, y: 200, width: 400, height: 300)),
            rememberArea: { _ in },
            readFormat: { store.format },
            setFormat: {
                store.format = $0
                store.updates.append($0)
            },
            readAudio: { RecordingAudio(systemAudio: true, microphone: false) },
            setSystemAudio: { _ in Issue.record("Audio toggle should be ignored in GIF mode") },
            setMicrophone: { _ in }
        )
        let run = Task { try await session.run() }
        let view = try await waitForTheFrameOverlay()
        let bar = try await waitForTheBar { if case .adjusting = $0 { true } else { false } }

        #expect(bar.format == .mp4)
        bar.formatControl.gifButton.performClick(nil)
        #expect(bar.format == .gif)
        #expect(store.updates == [.gif])
        #expect(!bar.systemAudioButton.isEnabled)
        bar.systemAudioButton.performClick(nil)

        store.format = .mp4
        NotificationCenter.default.post(name: Preferences.recordingFormatDidChangeNotification, object: nil)
        #expect(bar.format == .mp4)
        #expect(bar.systemAudioButton.isEnabled)
        #expect(bar.systemAudioButton.isActive)

        view.keyDown(with: try #require(escape(in: view.window)))
        #expect(try await run.value == nil)
    }
}

extension RecordingAreaOverlayTests {
    @Test func theBarStaysInFrontOfTheOverlayAfterTheFrameIsDragged() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let screen = try #require(NSScreen.main)
        let displayID = try #require(screen.displayID)
        let session = AreaRecordingSession(
            storage: storage.storage,
            remembered: (displayID, CGRect(x: 200, y: 200, width: 400, height: 300)),
            rememberArea: { _ in },
            readFormat: { .mp4 },
            readAudio: { .none }
        )
        let run = Task { try await session.run() }
        let view = try await waitForTheFrameOverlay()
        let overlay = try #require(view.window)
        let bar = try await waitForTheBar { if case .adjusting = $0 { true } else { false } }

        let inside = view.convert(CGPoint(x: 300, y: 300), to: nil)
        NSApp.postEvent(try mouseEvent(.leftMouseUp, at: inside, in: overlay), atStart: false)
        overlay.sendEvent(try mouseEvent(.leftMouseDown, at: inside, in: overlay))
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(20))
        }

        let middle = CGPoint(x: bar.frame.midX, y: bar.frame.midY)
        #expect(NSWindow.windowNumber(at: middle, belowWindowWithWindowNumber: 0) == bar.windowNumber)
        view.keyDown(with: try #require(escape(in: overlay)))
        #expect(try await run.value == nil)
    }

    private func mouseEvent(_ type: NSEvent.EventType, at location: CGPoint, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type,
            location: location,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ))
    }
}

@MainActor
struct TestStorage {
    let root: URL
    let storage: CaptureStorage

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        storage = CaptureStorage(rootDirectory: root)
    }

    func remove() {
        storage.removeFiles()
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor
private func visibleTexts(in view: NSView?) -> [String] {
    guard let view, !view.isHidden, !(view is NSButton) else { return [] }
    let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
    return own + view.subviews.flatMap { visibleTexts(in: $0) }
}

@MainActor
private func visibleButtons(in view: NSView?) -> [String] {
    guard let view, !view.isHidden else { return [] }
    let own = (view as? NSButton).flatMap { $0.title.isEmpty ? nil : [$0.title] } ?? []
    return own + view.subviews.flatMap { visibleButtons(in: $0) }
}

@MainActor
private func button(titled title: String, in view: NSView?) -> NSButton? {
    guard let view else { return nil }
    if let button = view as? NSButton, button.title == title { return button }
    return view.subviews.lazy.compactMap { button(titled: title, in: $0) }.first
}

@MainActor
private func middleOfInk(of button: NSButton, inColumnsOf part: CGRect) throws -> CGFloat {
    let content = try #require(button.window?.contentView)
    let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
    content.cacheDisplay(in: content.bounds, to: rep)
    let scale = CGFloat(rep.pixelsWide) / content.bounds.width
    let frame = button.convert(button.bounds, to: content)
    let columns = button.convert(part, to: content)
    func color(_ x: Int, _ y: Int) -> NSColor? { rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) }
    let rows = Int((content.bounds.height - frame.maxY) * scale)..<Int((content.bounds.height - frame.minY) * scale)
    let bezel = try #require(color(Int((frame.minX + 4) * scale), (rows.lowerBound + rows.upperBound) / 2))
    let inked = rows.filter { y in
        (Int(columns.minX * scale)..<Int(columns.maxX * scale)).contains { x in
            guard let pixel = color(x, y) else { return false }
            return abs(pixel.redComponent - bezel.redComponent) + abs(pixel.greenComponent - bezel.greenComponent)
                + abs(pixel.blueComponent - bezel.blueComponent) > 0.5
        }
    }
    let top = try #require(inked.first)
    let bottom = try #require(inked.last) + 1
    return CGFloat(top + bottom) / 2 / scale
}

@MainActor
func waitForTheFrameOverlay() async throws -> RecordingAreaView {
    for _ in 0..<100 {
        let views = NSApp.windows.compactMap { $0 as? OverlayPanel }
            .filter(\.isVisible)
            .compactMap { $0.contentView as? RecordingAreaView }
        if let view = views.first(where: { $0.frameRect != nil }) ?? views.first {
            return view
        }
        try await Task.sleep(for: .milliseconds(20))
    }
    throw CocoaError(.featureUnsupported)
}

@MainActor
func waitForTheBar(
    in state: (RecordingControlPanel.Status) -> Bool
) async throws -> RecordingControlPanel {
    for _ in 0..<150 {
        let bars = NSApp.windows.compactMap { $0 as? RecordingControlPanel }.filter(\.isVisible)
        if let bar = bars.first(where: { state($0.status) }) {
            return bar
        }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("The bar never got there")
    throw CocoaError(.featureUnsupported)
}

@MainActor
func escape(in window: NSWindow?) -> NSEvent? {
    NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: [],
        timestamp: 0,
        windowNumber: window?.windowNumber ?? 0,
        context: nil,
        characters: "\u{1b}",
        charactersIgnoringModifiers: "\u{1b}",
        isARepeat: false,
        keyCode: UInt16(kVK_Escape)
    )
}
