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

    @Test func whileRecordingTheIconIsAStopButtonInsteadOfTheMenu() throws {
        let coordinator = CaptureCoordinator(thumbnailController: ThumbnailController(), ensurePermission: { false })
        let controller = StatusItemController(
            captureCoordinator: coordinator,
            settingsWindowController: SettingsWindowController()
        )
        let statusItem = try #require(Mirror(reflecting: controller).descendant("statusItem") as? NSStatusItem)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let menu = try #require(statusItem.menu)
        #expect(menu.items.map(\.title).contains(String(localized: "Record Area")))
        #expect(menu.items.map(\.title).contains(String(localized: "Record Window")))
        #expect(menu.items.map(\.title).contains(String(localized: "Record Fullscreen")))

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
}
