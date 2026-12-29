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
        let coordinator = CaptureCoordinator(thumbnailController: ThumbnailController(), ensurePermission: { false })
        let controller = StatusItemController(
            captureCoordinator: coordinator,
            settingsWindowController: SettingsWindowController(),
            openFolder: { openedFolders.append($0) }
        )
        let statusItem = try #require(Mirror(reflecting: controller).descendant("statusItem") as? NSStatusItem)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let menu = try #require(statusItem.menu)
        let item = try #require(menu.item(withTitle: String(localized: "Open Save Folder")))

        menu.performActionForItem(at: menu.index(of: item))

        #expect(openedFolders.map(\.path) == [Preferences.saveDirectory().path])
    }

    @Test func itemsWithTheSameShortNameRunAndSpeakTheirOwnCommand() throws {
        let coordinator = CaptureCoordinator(thumbnailController: ThumbnailController(), ensurePermission: { false })
        let controller = StatusItemController(
            captureCoordinator: coordinator,
            settingsWindowController: SettingsWindowController()
        )
        let statusItem = try #require(Mirror(reflecting: controller).descendant("statusItem") as? NSStatusItem)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let menu = try #require(statusItem.menu)
        let sections = menu.items.split(whereSeparator: \.isSeparatorItem).map(Array.init)
        let commands: [(section: Int, header: String, items: [(title: String, spoken: String, action: String)])] = [
            (0, String(localized: "Screenshot"), [
                (String(localized: "Area"), String(localized: "Capture Area"), "captureArea"),
                (String(localized: "Window"), String(localized: "Capture Window"), "captureWindow"),
                (String(localized: "Fullscreen"), String(localized: "Capture Fullscreen"), "captureFullscreen"),
            ]),
            (1, String(localized: "Recording"), [
                (String(localized: "Area"), String(localized: "Record Area"), "recordArea"),
                (String(localized: "Window"), String(localized: "Record Window"), "recordWindow"),
                (String(localized: "Fullscreen"), String(localized: "Record Fullscreen"), "recordFullscreen"),
            ]),
        ]

        for (section, header, items) in commands {
            #expect(sections[section].first?.title == header)
            for (title, spoken, action) in items {
                let item = try #require(sections[section].first { $0.title == title })
                #expect(item.accessibilityTitle() == spoken)
                #expect(item.action == NSSelectorFromString(action))
            }
        }
    }

    @Test func settingsKeepsTheCommandKeyInItsShortcut() throws {
        let coordinator = CaptureCoordinator(thumbnailController: ThumbnailController(), ensurePermission: { false })
        let controller = StatusItemController(
            captureCoordinator: coordinator,
            settingsWindowController: SettingsWindowController()
        )
        let statusItem = try #require(Mirror(reflecting: controller).descendant("statusItem") as? NSStatusItem)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let item = try #require(statusItem.menu?.item(withTitle: String(localized: "Settings…")))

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

        coordinator.onRecordingChange?(false)
        #expect(statusItem.menu === menu)
        #expect(statusItem.button?.action == nil)
    }
}
