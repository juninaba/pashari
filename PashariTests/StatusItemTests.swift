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
        let item = try #require(menu.item(withTitle: String(localized: "Capture Text")))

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

    @Test func theMenuUnpinsEverythingAndSaysHowMuch() throws {
        let bar = try MenuBar()
        defer { bar.remove() }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = CaptureStorage(rootDirectory: root)
        let pins = PinnedScreenshotController(storage: storage)
        var unpinned = 0
        pins.onUnpin = { _, _ in unpinned += 1 }
        bar.coordinator.pinController = pins
        func pinTitle() -> String? {
            bar.menu.delegate?.menuNeedsUpdate?(bar.menu)
            return bar.visibleTitles.first { $0.contains(/\d/) }
        }
        func pin() {
            let image = TestImages.make(width: 40, height: 20)
            let screenshot = Screenshot(image: image, scale: 1, capturedAt: Date())
            #expect(pins.show(PendingCapture(screenshot: screenshot, storage: storage)))
        }

        #expect(pinTitle() == nil)
        pin()
        #expect(pinTitle() == String(localized: "Unpin 1 Screenshot"))
        pin()
        pin()
        #expect(pinTitle() == String(localized: "Unpin All \(3) Screenshots"))

        let index = try #require(bar.menu.items.firstIndex { $0.title == pinTitle() })
        bar.menu.performActionForItem(at: index)
        #expect(unpinned == 3)
        #expect(pinTitle() == nil)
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
        String(localized: "Capture Text"),
        String(localized: "Area"),
        String(localized: "Window"),
        String(localized: "Fullscreen"),
    ]

    let coordinator: CaptureCoordinator
    let menu: NSMenu
    private let controller: StatusItemController
    private let statusItem: NSStatusItem

    init(
        makeWindowRecordingSession: @escaping @MainActor (CaptureStorage) -> WindowRecordingSession = {
            WindowRecordingSession(storage: $0)
        }
    ) throws {
        coordinator = CaptureCoordinator(
            thumbnailController: ThumbnailController(),
            ensurePermission: { true },
            makeWindowRecordingSession: makeWindowRecordingSession
        )
        controller = StatusItemController(
            captureCoordinator: coordinator,
            settingsWindowController: SettingsWindowController()
        )
        statusItem = try #require(Mirror(reflecting: controller).descendant("statusItem") as? NSStatusItem)
        menu = try #require(statusItem.menu)
        menu.update()
    }

    var visibleTitles: [String] { visibleItems.map(\.title) }
    var disabledTitles: [String] { visibleItems.filter { !$0.isEnabled }.map(\.title) }

    private var visibleItems: [NSMenuItem] {
        menu.items.filter { !$0.isHidden && !$0.isSeparatorItem && !$0.isSectionHeader }
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(statusItem)
    }
}
