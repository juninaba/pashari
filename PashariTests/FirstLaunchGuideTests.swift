import AppKit
import KeyboardShortcuts
import Testing

@testable import Pashari

@MainActor
struct FirstLaunchProgressTests {
    @Test func someoneNewStartsWithThePermission() {
        let defaults = MemoryDefaults()

        #expect(FirstLaunchProgress(defaults: defaults).step == .permission)
        // The shortcuts are saved right after this at the first launch, and
        // must not end the guide at the second.
        defaults.set("{}", forKey: "KeyboardShortcuts_captureArea")
        #expect(FirstLaunchProgress(defaults: defaults).step == .permission)
    }

    /// Also when they have cleared the shortcut, which is saved as false.
    @Test(arguments: [true, false])
    func someoneWhoUpdatesSeesNoGuide(hasShortcut: Bool) {
        let defaults = MemoryDefaults()
        defaults.set(hasShortcut ? "{}" : false, forKey: "KeyboardShortcuts_captureArea")

        #expect(FirstLaunchProgress(defaults: defaults).step == nil)
    }

    /// `FirstLaunchProgress` relies on the name the package saves it under.
    @Test func theAppSavesTheAreaShortcutUnderTheNameThatTellsUpdatesApart() {
        _ = KeyboardShortcuts.Name.captureArea
        #expect(UserDefaults.standard.object(forKey: "KeyboardShortcuts_captureArea") != nil)
    }

    @Test(arguments: FirstLaunchStep.allCases)
    func theGuideGoesOnWhereItWas(step: FirstLaunchStep) {
        let defaults = MemoryDefaults()
        FirstLaunchProgress(defaults: defaults).save(step)

        #expect(FirstLaunchProgress(defaults: defaults).step == step)
    }

    @Test func onceOverItStaysOver() {
        let defaults = MemoryDefaults()
        FirstLaunchProgress(defaults: defaults).finish()

        #expect(FirstLaunchProgress(defaults: defaults).step == nil)
    }

    /// The tests run inside the app, with the user's own settings.
    @Test func theAppThatRunsTheTestsHasNoGuide() throws {
        let delegate = try #require(NSApp.delegate as? AppDelegate)
        #expect(delegate.firstLaunchGuide == nil)
    }
}

@MainActor
@Suite(.serialized, .takesTurnsOnTheScreen)
struct FirstLaunchGuideTests {
    private final class FakeSystem {
        let defaults = MemoryDefaults()
        var isGranted = false
        var hasAsked = false
        var requests = 0
        var isWaitingForSettings = false
        var reopenings = 0
        var taken: Set<KeyboardShortcuts.Name> = []

        func makeGuide() -> FirstLaunchGuideController {
            FirstLaunchGuideController(
                progress: FirstLaunchProgress(defaults: defaults),
                environment: .init(
                    isGranted: { [unowned self] in isGranted },
                    hasAsked: { [unowned self] in hasAsked },
                    askForPermission: { [unowned self] in
                        requests += 1
                        hasAsked = true
                        isWaitingForSettings = true
                    },
                    stopAskingForPermission: { [unowned self] in isWaitingForSettings = false },
                    reopenPashari: { [unowned self] in reopenings += 1 },
                    // Leaves the focus with the user.
                    activatePashari: {}
                ),
                conflicts: ShortcutConflicts(
                    isTaken: { [unowned self] in taken.contains($0) },
                    openKeyboardSettings: {}
                )
            )
        }

        var savedStep: FirstLaunchStep? { FirstLaunchProgress(defaults: defaults).step }
    }

    private func makeCoordinator() -> (CaptureCoordinator, ThumbnailController) {
        let thumbnails = ThumbnailController()
        let coordinator = CaptureCoordinator(
            thumbnailController: thumbnails, ensurePermission: { true }, playShutterSound: {}
        )
        return (coordinator, thumbnails)
    }

    private var sampleScreenshot: Screenshot {
        Screenshot(image: TestImages.make(width: 20, height: 10), scale: 1, capturedAt: Date())
    }

    // MARK: - Steps

    @Test func nothingOpensForSomeoneWhoUpdates() {
        let system = FakeSystem()
        system.defaults.set("{}", forKey: "KeyboardShortcuts_captureArea")
        let guide = system.makeGuide()

        guide.show()

        #expect(guide.window == nil)
        #expect(!guide.isUnfinished)
    }

    @Test func everyStepCanBePassedWithoutDoingWhatItSays() {
        let system = FakeSystem()
        let guide = system.makeGuide()
        guide.show()
        #expect(guide.window?.isVisible == true)
        #expect(guide.model.step == .permission)

        guide.goOn()
        #expect(guide.model.step == .shortcuts)
        guide.goOn()
        #expect(guide.model.step == .capture)
        guide.goOn()

        #expect(guide.window == nil)
        #expect(system.requests == 0)
        #expect(system.savedStep == nil)
    }

    @Test(arguments: FirstLaunchStep.allCases)
    func closingTheWindowEndsTheGuideForGood(step: FirstLaunchStep) throws {
        let system = FakeSystem()
        FirstLaunchProgress(defaults: system.defaults).save(step)
        let guide = system.makeGuide()
        guide.show()
        let window = try #require(guide.window)

        window.performClose(nil)

        #expect(!window.isVisible)
        guide.show()
        #expect(guide.window == nil)
        let nextLaunch = system.makeGuide()
        nextLaunch.show()
        #expect(nextLaunch.window == nil)
    }

    /// Its card would otherwise come up beside another page, minutes later.
    @Test(arguments: [true, false])
    func givingUpOnThePermissionEndsTheWaitForSystemSettings(byClosing: Bool) {
        let system = FakeSystem()
        let guide = system.makeGuide()
        guide.show()
        defer { guide.finish() }
        guide.askForPermission()
        #expect(system.isWaitingForSettings)

        if byClosing {
            guide.window?.performClose(nil)
        } else {
            guide.goOn()
        }

        #expect(!system.isWaitingForSettings)
        // Nor does the guide come back from a visit for something else.
        guide.window?.orderOut(nil)
        guide.appDidActivate(SystemSettingsWindow.bundleIdentifier, isOrdinary: true)
        guide.appDidActivate("com.apple.finder", isOrdinary: true)
        #expect(guide.window?.isVisible != true)
    }

    @Test func afterReopeningForThePermissionTheGuideGoesOnWithTheShortcuts() {
        let system = FakeSystem()
        let first = system.makeGuide()
        first.show()
        first.askForPermission()
        #expect(first.model.hasAskedForPermission)
        #expect(system.savedStep == .permission)
        // Pashari quits here, which closes no windows.
        first.window?.orderOut(nil)

        system.isGranted = true
        let second = system.makeGuide()
        second.show()
        defer { second.finish() }

        #expect(second.model.step == .shortcuts)
        #expect(system.savedStep == .shortcuts)
    }

    @Test func aPermissionThatCountsAtOnceMovesTheGuideOn() async throws {
        let system = FakeSystem()
        let guide = system.makeGuide()
        guide.show()
        defer { guide.finish() }

        system.isGranted = true
        for _ in 0..<150 where guide.model.step == .permission {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(guide.model.step == .shortcuts)
    }

    @Test func aFirstScreenshotWithoutThePermissionLeadsBackToIt() {
        let system = FakeSystem()
        FirstLaunchProgress(defaults: system.defaults).save(.capture)
        let guide = system.makeGuide()
        guide.show()
        defer { guide.finish() }

        guide.takeFirstScreenshot()

        #expect(guide.model.step == .permission)
    }

    // MARK: - System Settings

    @Test func theGuideComesBackOnceTheUserLeavesSystemSettings() {
        let system = FakeSystem()
        let guide = system.makeGuide()
        guide.show()
        defer { guide.finish() }
        guide.askForPermission()
        // Stands in for System Settings covering it.
        guide.window?.orderOut(nil)

        guide.appDidActivate(SystemSettingsWindow.bundleIdentifier, isOrdinary: true)
        #expect(guide.window?.isVisible == false)
        // The password for the switch.
        guide.appDidActivate("com.apple.SecurityAgent", isOrdinary: false)
        #expect(guide.window?.isVisible == false)

        system.isGranted = true
        guide.appDidActivate("com.apple.finder", isOrdinary: true)
        #expect(guide.window?.isVisible == true)
        #expect(guide.model.step == .shortcuts)

        // Once per trip.
        guide.window?.orderOut(nil)
        guide.appDidActivate(SystemSettingsWindow.bundleIdentifier, isOrdinary: true)
        guide.appDidActivate("com.apple.finder", isOrdinary: true)
        #expect(guide.window?.isVisible == false)
    }

    // MARK: - Captures

    @Test func theGuideIsGoneDuringACaptureAndBackAfterOneThatWasCancelled() async throws {
        let system = FakeSystem()
        FirstLaunchProgress(defaults: system.defaults).save(.capture)
        let guide = system.makeGuide()
        let (coordinator, _) = makeCoordinator()
        guide.follow(coordinator)
        guide.show()
        defer { guide.finish() }

        var wasVisible: Bool?
        let task = try #require(coordinator.run {
            wasVisible = guide.window?.isVisible
            // Say from Spotlight, with the selection on screen.
            guide.show()
            #expect(guide.window?.isVisible == false)
            return nil
        })
        #expect(guide.window?.isVisible == false)
        await task.value

        #expect(wasVisible == false)
        #expect(guide.window?.isVisible == true)
        #expect(guide.model.step == .capture)
    }

    @Test func theFirstScreenshotEndsTheGuide() async throws {
        let system = FakeSystem()
        FirstLaunchProgress(defaults: system.defaults).save(.capture)
        let guide = system.makeGuide()
        let (coordinator, thumbnails) = makeCoordinator()
        defer {
            while let card = thumbnails.cards.first { card.onClose?() }
        }
        guide.follow(coordinator)
        guide.show()

        let task = try #require(coordinator.run { sampleScreenshot })
        await task.value

        #expect(thumbnails.pendingCount == 1)
        #expect(guide.window == nil)
        #expect(system.savedStep == nil)
    }

    @Test func aScreenshotDuringAnEarlierStepLeavesTheGuideThere() async throws {
        let system = FakeSystem()
        FirstLaunchProgress(defaults: system.defaults).save(.shortcuts)
        let guide = system.makeGuide()
        let (coordinator, thumbnails) = makeCoordinator()
        defer {
            while let card = thumbnails.cards.first { card.onClose?() }
        }
        guide.follow(coordinator)
        guide.show()
        defer { guide.finish() }

        let task = try #require(coordinator.run { sampleScreenshot })
        await task.value

        #expect(guide.window?.isVisible == true)
        #expect(guide.model.step == .shortcuts)
    }

    /// ScreenCaptureKit lists what the window server has on screen.
    @Test func theWindowServerHasTakenTheGuideAwayBeforeThePicture() async throws {
        let system = FakeSystem()
        FirstLaunchProgress(defaults: system.defaults).save(.capture)
        let guide = system.makeGuide()
        let (coordinator, _) = makeCoordinator()
        guide.follow(coordinator)
        guide.show()
        defer { guide.finish() }
        let window = try #require(guide.window)
        try await waitUntilOnScreen(window)

        var isOnScreen: Bool?
        let task = try #require(coordinator.run {
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] ?? []
            isOnScreen = windows.contains { $0[kCGWindowNumber] as? Int == window.windowNumber }
            return nil
        })
        await task.value

        #expect(isOnScreen == false)
    }
}
