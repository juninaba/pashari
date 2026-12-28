import AppKit
import ScreenCaptureKit

struct FrozenScreen {
    let screen: NSScreen
    let screenshot: Screenshot
}

enum ScreenCapturer {
    static func captureDisplay(_ screen: NSScreen) async throws -> Screenshot {
        let content = try await shareableContent()
        return try await capture(screen, content: content)
    }

    static func captureAllDisplays() async throws -> [FrozenScreen] {
        let content = try await shareableContent()
        var frozenScreens: [FrozenScreen] = []
        for screen in NSScreen.screens {
            let screenshot = try await capture(screen, content: content)
            frozenScreens.append(FrozenScreen(screen: screen, screenshot: screenshot))
        }
        return frozenScreens
    }

    static func selectableWindows() async throws -> [SCWindow] {
        let content = try await shareableContent()

        let stackingOrder = windowIDsFrontToBack()
        let position = Dictionary(
            stackingOrder.enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        return content.windows
            .filter { window in
                window.windowLayer == 0
                    && window.isOnScreen
                    && window.owningApplication != nil
                    && window.frame.width >= minimumWindowSide
                    && window.frame.height >= minimumWindowSide
                    && position[window.windowID] != nil
            }
            .sorted { position[$0.windowID]! < position[$1.windowID]! }
    }

    static func captureWindow(_ window: SCWindow) async throws -> Screenshot {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let screenFrame = ScreenGeometry.flipped(
            window.frame,
            primaryScreenHeight: ScreenGeometry.primaryScreenHeight
        )

        let scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.width = Int((filter.contentRect.width * scale).rounded())
        configuration.height = Int((filter.contentRect.height * scale).rounded())
        configuration.captureResolution = .best
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: configuration
        )
        return Screenshot(image: image, scale: scale, capturedAt: Date(), screenFrame: screenFrame)
    }

    private static let minimumWindowSide: CGFloat = 40

    private static func windowIDsFrontToBack() -> [CGWindowID] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard
            let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[CFString: Any]]
        else {
            return []
        }
        return list.compactMap { $0[kCGWindowNumber] as? CGWindowID }
    }

    static func windowExists(_ windowID: CGWindowID) -> Bool {
        guard windowID != kCGNullWindowID else { return false }
        var raw: UnsafeRawPointer? = UnsafeRawPointer(bitPattern: Int(windowID))
        guard
            let ids = CFArrayCreate(nil, &raw, 1, nil),
            let list = CGWindowListCreateDescriptionFromArray(ids) as? [[CFString: Any]]
        else {
            return true
        }
        return !list.isEmpty
    }

    private static func shareableContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    private static func capture(
        _ screen: NSScreen,
        content: SCShareableContent
    ) async throws -> Screenshot {
        let screenFrame = screen.frame
        guard
            let displayID = screen.displayID,
            let display = content.displays.first(where: { $0.displayID == displayID })
        else {
            throw CaptureError.displayNotFound
        }

        let filter = displayFilter(of: display, in: content)

        let scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.width = Int((filter.contentRect.width * scale).rounded())
        configuration.height = Int((filter.contentRect.height * scale).rounded())
        configuration.captureResolution = .best
        configuration.showsCursor = false

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: configuration
        )
        return Screenshot(image: image, scale: scale, capturedAt: Date(), screenFrame: screenFrame)
    }

    static func ownWindowsToHide(in content: SCShareableContent) -> [SCWindow] {
        let ownProcessID = ProcessInfo.processInfo.processIdentifier
        let levelsToHide: Set<Int> = [
            ThumbnailPanel.windowLevel.rawValue,
            OverlayPanel.windowLevel.rawValue,
            NSWindow.Level.popUpMenu.rawValue,
        ]
        return content.windows.filter { window in
            window.owningApplication?.processID == ownProcessID
                && levelsToHide.contains(window.windowLayer)
        }
    }

    static func shareableContentListingPashari() async throws -> SCShareableContent {
        let ownProcessID = ProcessInfo.processInfo.processIdentifier
        var content = try await shareableContent()
        var attempts = 1
        while !content.applications.contains(where: { $0.processID == ownProcessID }), attempts < 10 {
            try await Task.sleep(for: .milliseconds(30))
            content = try await shareableContent()
            attempts += 1
        }
        return content
    }

    static func recordingFilter(for screen: NSScreen) async throws -> SCContentFilter {
        let content = try await shareableContentListingPashari()
        guard
            let displayID = screen.displayID,
            let display = content.displays.first(where: { $0.displayID == displayID })
        else {
            throw CaptureError.displayNotFound
        }
        return displayFilter(of: display, in: content)
    }

    static func displayFilter(of display: SCDisplay, in content: SCShareableContent) -> SCContentFilter {
        let ownProcessID = ProcessInfo.processInfo.processIdentifier
        let hidden = ownWindowsToHide(in: content)
        guard let pashari = content.applications.first(where: { $0.processID == ownProcessID }) else {
            return SCContentFilter(display: display, excludingWindows: hidden)
        }
        let hiddenIDs = Set(hidden.map(\.windowID))
        let shown = content.windows.filter { window in
            window.owningApplication?.processID == ownProcessID && !hiddenIDs.contains(window.windowID)
        }
        return SCContentFilter(display: display, excludingApplications: [pashari], exceptingWindows: shown)
    }
}
