import AppKit
import KeyboardShortcuts
import SwiftUI
import Testing

@testable import Pashari

@MainActor
struct ShortcutConflictTests {
    private final class FakeMacOS {
        var taken: Set<KeyboardShortcuts.Name> = []
        lazy var conflicts = ShortcutConflicts { [unowned self] in taken.contains($0) }
    }

    @Test func onlyShortcutsThatMacOSUsesAreListed() {
        let macOS = FakeMacOS()
        macOS.taken = [.captureWindow, .captureFullscreen, .init("notOfPashari")]

        macOS.conflicts.refresh()

        #expect(macOS.conflicts.names == [.captureWindow, .captureFullscreen])
    }

    @Test func turningOneOffInMacOSShowsOnceTheUserLeavesSystemSettings() {
        let macOS = FakeMacOS()
        macOS.taken = [.captureWindow, .captureFullscreen]
        macOS.conflicts.refresh()

        macOS.taken = [.captureFullscreen]
        activateAnApp()

        #expect(macOS.conflicts.names == [.captureFullscreen])
    }

    /// Settings and the first launch guide each list them, and may both be
    /// open.
    @Test func aKeyChangedInOneWindowUpdatesTheOther() {
        let macOS = FakeMacOS()
        macOS.taken = [.captureWindow]
        macOS.conflicts.refresh()

        macOS.taken = []
        NotificationCenter.default.post(name: ShortcutConflicts.shortcutDidChange, object: nil)

        #expect(macOS.conflicts.names.isEmpty)
    }

    @Test func nothingIsLookedUpWhileNoWindowShowsIt() {
        var lookups = 0
        let conflicts = ShortcutConflicts { _ in
            lookups += 1
            return true
        }
        conflicts.isShown = { false }

        activateAnApp()

        #expect(lookups == 0)
        #expect(conflicts.names.isEmpty)
    }

    @Test func settingsGrowOnlyForConflicts() {
        let macOS = FakeMacOS()
        func height() -> CGFloat {
            let view = VStack(spacing: 0) {
                ShortcutRow(title: "Capture Window", name: .captureWindow, conflicts: macOS.conflicts)
                ShortcutConflictHelp(conflicts: macOS.conflicts)
            }
            return NSHostingView(rootView: view.frame(width: 380)).fittingSize.height
        }
        let quiet = height()
        let recorder = KeyboardShortcuts.Recorder("Capture Window", name: .captureWindow)
        #expect(quiet == NSHostingView(rootView: recorder.frame(width: 380)).fittingSize.height)

        macOS.taken = [.captureWindow]
        macOS.conflicts.refresh()
        #expect(height() > quiet + 30)
    }

    private func activateAnApp() {
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification,
            object: NSWorkspace.shared
        )
    }
}
