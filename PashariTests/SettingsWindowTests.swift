import AppKit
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

    @Test func theNoteAboutGIFAudioDoesNotChangeTheWindowSize() {
        let sizes = [RecordingFormat.mp4, .gif].map { format in
            NSHostingView(rootView: SettingsView(model: SettingsModel(readRecordingFormat: { format }))).fittingSize
        }
        #expect(sizes[0] == sizes[1])
    }

    @Test func theCardsFollowAnAppearanceChangeWhileSettingsAreOpen() async throws {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: SettingsModel())))
        SettingsWindowController.fit(window, in: nil)
        let content = try #require(window.contentView)

        var brightness: [CGFloat] = []
        for name in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
            window.appearance = NSAppearance(named: name)
            try await Task.sleep(for: .milliseconds(100))
            window.displayIfNeeded()
            let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            // Between the edge of the first card and its rows.
            let scale = CGFloat(bitmap.pixelsWide) / content.bounds.width
            let color = try #require(bitmap.colorAt(x: Int(27 * scale), y: Int(200 * scale)))
            brightness.append(try #require(color.usingColorSpace(.sRGB)).brightnessComponent)
        }
        #expect(brightness[0] > 0.9)
        #expect(brightness[1] < 0.3)
        #expect(brightness[2] > 0.9)
    }
}
