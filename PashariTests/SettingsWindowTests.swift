import AppKit
import KeyboardShortcuts
import SwiftUI
import Testing

@testable import Pashari

@MainActor
struct SettingsWindowTests {
    @Test func settingsFitAShorterDisplayAndGrowDownwardAgain() {
        let host = NSHostingController(rootView: SettingsView(model: SettingsModel()))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.setFrameTopLeftPoint(CGPoint(x: 20, y: 1950))
        let initialTop = window.frame.maxY

        let tallDisplay = CGRect(x: 0, y: 0, width: 900, height: 2000)
        SettingsWindowController.fit(window, in: tallDisplay)
        let naturalFrame = window.frame
        #expect(naturalFrame.maxY == initialTop)
        #expect(naturalFrame.width > naturalFrame.height)

        let shortDisplay = CGRect(x: 0, y: 50, width: 900, height: naturalFrame.height - 40)
        SettingsWindowController.fit(window, in: shortDisplay)
        let shortenedFrame = window.frame
        #expect(shortDisplay.contains(shortenedFrame))
        #expect(shortenedFrame.height == shortDisplay.height)

        SettingsWindowController.fit(window, in: tallDisplay)
        #expect(window.frame.height > shortenedFrame.height)
        #expect(tallDisplay.contains(window.frame))
        #expect(window.frame.maxY == shortenedFrame.maxY)
    }

    @Test func anEmptyShortcutFieldGoesBackToOurWordsAfterRecording() async throws {
        let name = KeyboardShortcuts.Name("emptyShortcutFieldTest")
        let recorder = KeyboardShortcuts.RecorderCocoa(for: name)
        let observation = recorder.replaceEmptyPlaceholder(with: "Ours")
        defer { observation.invalidate() }
        #expect(recorder.placeholderString == "Ours")

        let window = NSWindow(contentRect: recorder.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(recorder)
        // Adding the recorder keeps it from taking focus for one turn.
        try await waitUntil { recorder.canBecomeKeyView }

        #expect(window.makeFirstResponder(recorder))
        #expect(recorder.placeholderString != "Ours")

        window.makeFirstResponder(nil)
        try await waitUntil { recorder.placeholderString == "Ours" }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
