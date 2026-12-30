import AppKit
import Testing

@testable import Pashari

@MainActor
struct StatusItemTests {
    @Test func theMenuCanStartTextCapture() throws {
        var permissionChecks = 0
        let coordinator = CaptureCoordinator(
            thumbnailController: ThumbnailController(),
            ensurePermission: {
                permissionChecks += 1
                return false
            }
        )
        let controller = StatusItemController(
            captureCoordinator: coordinator,
            settingsWindowController: SettingsWindowController()
        )
        let statusItem = try #require(Mirror(reflecting: controller).descendant("statusItem") as? NSStatusItem)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let menu = try #require(statusItem.menu)
        let item = try #require(menu.item(withTitle: String(localized: "Copy Text from Screen")))

        menu.performActionForItem(at: menu.index(of: item))

        #expect(permissionChecks == 1)
    }

    @Test func theMenuOpensTheSaveFolder() throws {
        var openedFolders: [URL] = []
        // nil when the folder is gone and the user picks no other.
        var saveDirectory: URL?
        let coordinator = CaptureCoordinator(thumbnailController: ThumbnailController(), ensurePermission: { false })
        let controller = StatusItemController(
            captureCoordinator: coordinator,
            settingsWindowController: SettingsWindowController(),
            saveDirectory: { saveDirectory },
            openFolder: { openedFolders.append($0) }
        )
        let statusItem = try #require(Mirror(reflecting: controller).descendant("statusItem") as? NSStatusItem)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let menu = try #require(statusItem.menu)
        let item = try #require(menu.item(withTitle: String(localized: "Open Save Folder")))

        menu.performActionForItem(at: menu.index(of: item))
        #expect(openedFolders.isEmpty)

        let folder = URL(filePath: "/Volumes/External/Screenshots")
        saveDirectory = folder
        menu.performActionForItem(at: menu.index(of: item))
        #expect(openedFolders == [folder])
    }

    @Test func itemsWithTheSameShortNameRunAndSpeakTheirOwnCommand() throws {
        let bar = try MenuBar()
        defer { bar.remove() }
        let sections = bar.menu.items.split(whereSeparator: \.isSeparatorItem)
        let commands: [(header: String, items: [(title: String, spoken: String, action: String)])] = [
            (String(localized: "Screenshot"), [
                (String(localized: "Area"), String(localized: "Capture Area"), "captureArea"),
                (String(localized: "Window"), String(localized: "Capture Window"), "captureWindow"),
                (String(localized: "Fullscreen"), String(localized: "Capture Fullscreen"), "captureFullscreen"),
            ]),
            (String(localized: "Recording"), [
                (String(localized: "Area"), String(localized: "Record Area"), "recordArea"),
                (String(localized: "Window"), String(localized: "Record Window"), "recordWindow"),
                (String(localized: "Fullscreen"), String(localized: "Record Fullscreen"), "recordFullscreen"),
            ]),
        ]

        for (header, items) in commands {
            let section = try #require(sections.first { $0.first?.title == header })
            for (title, spoken, action) in items {
                let item = try #require(section.first { $0.title == title })
                #expect(item.accessibilityTitle() == spoken)
                #expect(item.action == NSSelectorFromString(action))
            }
        }
    }

    @Test func settingsKeepsTheCommandKeyInItsShortcut() throws {
        let bar = try MenuBar()
        defer { bar.remove() }
        let item = try #require(bar.menu.item(withTitle: String(localized: "Settings…")))

        #expect(item.keyEquivalent == ",")
        #expect(item.keyEquivalentModifierMask == .command)
    }

    @Test func whileRecordingTheIconIsAStopButtonInsteadOfTheMenu() throws {
        let coordinator = CaptureCoordinator(thumbnailController: ThumbnailController(), ensurePermission: { false })
        let controller = StatusItemController(
            captureCoordinator: coordinator,
            settingsWindowController: SettingsWindowController()
        )
        let statusItem = try #require(Mirror(reflecting: controller).descendant("statusItem") as? NSStatusItem)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let menu = try #require(statusItem.menu)

        coordinator.onRecordingChange?(true)
        #expect(statusItem.menu == nil)
        #expect(statusItem.button?.action == NSSelectorFromString("stopRecording"))
        #expect(statusItem.button?.image?.accessibilityDescription == String(localized: "Stop Recording"))
        #expect(statusItem.button?.toolTip == String(localized: "Stop Recording"))
        #expect(statusItem.button?.image?.isTemplate == false, "The menu bar would draw a template without its red")

        coordinator.onRecordingChange?(false)
        #expect(statusItem.menu === menu)
        #expect(statusItem.button?.action == nil)
        #expect(statusItem.button?.image?.isTemplate == true)
    }

    @Test func whileTextIsReadTheMenuGreysOutCapturesAndSaysWhy() async throws {
        let bar = try MenuBar()
        defer { bar.remove() }
        #expect(bar.visibleTitles.first == String(localized: "Area"))
        #expect(bar.disabledTitles.isEmpty)

        let (reading, finishReading) = AsyncStream.makeStream(of: Void.self)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let capture = try #require(bar.coordinator.runTextCapture(
            readCodes: { _ in
                start.finish()
                for await _ in reading {}
                return []
            },
            recognize: { _ in nil },
            showFeedback: { _ in }
        ) { Screenshot(image: TestImages.make(width: 20, height: 10), scale: 1, capturedAt: Date()) })
        #expect(bar.visibleTitles.first == String(localized: "Taking a screenshot…"))
        for await _ in started {}

        #expect(bar.visibleTitles.first == String(localized: "Reading text…"))
        #expect(bar.disabledTitles == [String(localized: "Reading text…")] + MenuBar.captureTitles)

        finishReading.finish()
        await capture.value
        #expect(bar.visibleTitles.first == String(localized: "Area"))
        #expect(bar.disabledTitles.isEmpty)
    }

    @Test func theActivityRowStaysInPlaceUntilAnOpenMenuCloses() async throws {
        let bar = try MenuBar()
        defer { bar.remove() }
        let (capturing, finishCapturing) = AsyncStream.makeStream(of: Void.self)

        bar.menu.delegate?.menuWillOpen?(bar.menu)
        let capture = try #require(bar.coordinator.run(as: .capturingScrollingArea) {
            for await _ in capturing {}
            return nil
        })
        #expect(bar.visibleTitles.first == String(localized: "Capturing a scrolling area…"))
        finishCapturing.finish()
        await capture.value

        #expect(bar.visibleTitles.first == String(localized: "Ready to capture"))
        #expect(bar.disabledTitles == [String(localized: "Ready to capture")])
        bar.menu.delegate?.menuDidClose?(bar.menu)
        bar.menu.delegate?.menuNeedsUpdate?(bar.menu)
        #expect(bar.visibleTitles.first == String(localized: "Area"))
    }

    @Test func aRecordingItemWorksOnlyWhenItsOwnRecordingCanMoveOn() async throws {
        let (choosing, finishChoosing) = AsyncStream.makeStream(of: Void.self)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let bar = try MenuBar(makeWindowRecordingSession: { storage in
            WindowRecordingSession(storage: storage, chooseWindow: {
                start.finish()
                for await _ in choosing {}
                return nil
            })
        })
        defer { bar.remove() }

        let recording = try #require(bar.coordinator.recordWindow())
        for await _ in started {}
        #expect(bar.disabledTitles == [String(localized: "Preparing to record…")] + MenuBar.captureTitles)

        finishChoosing.finish()
        await recording.value
        #expect(bar.disabledTitles.isEmpty)
    }

    @Test func theMenuUnpinsEverythingAndSaysHowMuch() async throws {
        let bar = try MenuBar()
        defer { bar.remove() }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let pins = PinnedScreenshotController(storage: CaptureStorage(rootDirectory: root))
        var unpinned = 0
        pins.onUnpin = { _, _ in unpinned += 1 }
        bar.coordinator.pinController = pins
        let index = try #require(bar.menu.items.firstIndex { $0.action == Selector(("unpinAll")) })
        let item = bar.menu.items[index]
        let screenshot = Screenshot(image: TestImages.make(width: 40, height: 20), scale: 1, capturedAt: Date())
        func openMenu() { bar.menu.delegate?.menuNeedsUpdate?(bar.menu) }

        openMenu()
        #expect(item.isHidden)
        try await pins.show(screenshot)
        openMenu()
        #expect(!item.isHidden)
        #expect(item.title == String(localized: "Unpin 1 Screenshot"))
        try await pins.show(screenshot)
        try await pins.show(screenshot)
        openMenu()
        #expect(item.title == String(localized: "Unpin All \(3) Screenshots"))

        bar.menu.performActionForItem(at: index)
        #expect(unpinned == 3)
        openMenu()
        #expect(item.isHidden)
    }

    @Test func theMenuNamesTheFormatAndAudioOfTheNextRecording() throws {
        let bar = try MenuBar()
        defer { bar.remove() }
        #expect(bar.menu.items.firstIndex(of: bar.options.item)
            == bar.menu.items.firstIndex { $0.action == NSSelectorFromString("recordFullscreen") }.map { $0 + 1 })

        // Changed outside the menu, as in Settings or on the Record Area bar.
        let cases: [(systemAudio: Bool, microphone: Bool, title: String)] = [
            (false, false, String(localized: "\("MP4") · No Audio")),
            (false, true, String(localized: "\("MP4") · Microphone On")),
            (true, false, String(localized: "\("MP4") · System Audio On")),
            (true, true, String(localized: "\("MP4") · Microphone and System Audio On")),
        ]
        for (systemAudio, microphone, title) in cases {
            Preferences.setRecordSystemAudio(systemAudio, in: bar.defaults)
            Preferences.setRecordMicrophone(microphone, in: bar.defaults)
            bar.open()
            #expect(bar.options.item.title == title)
            #expect(bar.options.item.accessibilityTitle() == String(localized: "Recording options: \(title)"))
            #expect(bar.options.symbol == (microphone ? "mic.fill" : "mic.slash"))
        }
    }

    @Test func aGIFNeverClaimsToRecordTheMicrophone() throws {
        let bar = try MenuBar()
        defer { bar.remove() }
        Preferences.setRecordMicrophone(true, in: bar.defaults)

        try bar.choose("GIF")
        #expect(Preferences.recordingFormat(in: bar.defaults) == .gif)
        #expect(bar.options.item.title == String(localized: "\("GIF") · No Audio"))
        #expect(bar.options.symbol == "mic.slash")
        #expect(bar.checkedOptions == ["GIF"])
        #expect(bar.disabledOptions == [String(localized: "System Audio"), String(localized: "Microphone")])

        // The choice of sources is kept for the next MP4.
        try bar.choose("MP4")
        #expect(bar.checkedOptions == ["MP4", String(localized: "Microphone")])
        #expect(bar.disabledOptions.isEmpty)
    }

    @Test func theMicrophoneTurnsOnOnlyWithPermission() async throws {
        var answers = [false, true]
        let bar = try MenuBar(requestMicrophone: { answers.removeFirst() })
        defer { bar.remove() }
        let microphone = String(localized: "Microphone")

        try bar.choose(String(localized: "System Audio"))
        try bar.choose(microphone)
        try await waitUntil { answers.count == 1 }
        bar.open()
        #expect(bar.checkedOptions == ["MP4", String(localized: "System Audio")])

        try bar.choose(microphone)
        try await waitUntil { answers.isEmpty }
        bar.open()
        #expect(bar.checkedOptions == ["MP4", String(localized: "System Audio"), microphone])

        // Turning it off needs no permission: a third request would crash.
        try bar.choose(microphone)
        #expect(bar.checkedOptions == ["MP4", String(localized: "System Audio")])
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }
}

@MainActor
private final class MenuBar {
    /// In menu order: five screenshot items, then three recording items.
    static let captureTitles = [
        String(localized: "Area"),
        String(localized: "Window"),
        String(localized: "Fullscreen"),
        String(localized: "Scrolling Area"),
        String(localized: "Copy Text from Screen"),
        String(localized: "Area"),
        String(localized: "Window"),
        String(localized: "Fullscreen"),
    ]

    let coordinator: CaptureCoordinator
    let menu: NSMenu
    let options: RecordingOptionsMenu
    /// Not the real preferences of whoever runs the tests.
    let defaults: UserDefaults
    private let controller: StatusItemController
    private let statusItem: NSStatusItem

    init(
        requestMicrophone: @escaping @MainActor () async -> Bool = { false },
        makeWindowRecordingSession: @escaping @MainActor (CaptureStorage) -> WindowRecordingSession = {
            WindowRecordingSession(storage: $0)
        }
    ) throws {
        coordinator = CaptureCoordinator(
            thumbnailController: ThumbnailController(),
            ensurePermission: { true },
            makeWindowRecordingSession: makeWindowRecordingSession
        )
        defaults = try #require(UserDefaults(suiteName: "StatusItemTests-\(UUID().uuidString)"))
        options = RecordingOptionsMenu(defaults: defaults, requestMicrophone: requestMicrophone)
        controller = StatusItemController(
            captureCoordinator: coordinator,
            settingsWindowController: SettingsWindowController(),
            recordingOptions: options
        )
        statusItem = try #require(Mirror(reflecting: controller).descendant("statusItem") as? NSStatusItem)
        menu = try #require(statusItem.menu)
        menu.update()
    }

    var visibleTitles: [String] { visibleItems.map(\.title) }
    var disabledTitles: [String] { visibleItems.filter { !$0.isEnabled }.map(\.title) }

    var checkedOptions: [String] { optionItems.filter { $0.state == .on }.map(\.title) }
    var disabledOptions: [String] { optionItems.filter { !$0.isEnabled }.map(\.title) }

    private var optionItems: [NSMenuItem] {
        (options.item.submenu?.items ?? []).filter { !$0.isSeparatorItem && !$0.isSectionHeader }
    }

    /// What AppKit does before it shows the menu.
    func open() {
        menu.delegate?.menuNeedsUpdate?(menu)
        options.item.submenu?.update()
    }

    func choose(_ option: String) throws {
        let submenu = try #require(options.item.submenu)
        submenu.performActionForItem(at: submenu.indexOfItem(withTitle: option))
        open()
    }

    private var visibleItems: [NSMenuItem] {
        menu.items.filter { !$0.isHidden && !$0.isSeparatorItem && !$0.isSectionHeader }
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(statusItem)
    }
}
