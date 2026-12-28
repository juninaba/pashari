import AppKit
import ScreenCaptureKit

final class WindowSelectionSession {
    private let cursor: NSCursor
    private var windows: [SCWindow] = []
    private var frames: [CGRect] = []
    private var highlightedIndex: Int?

    private var panels: [OverlayPanel] = []
    private var views: [WindowSelectionView] = []
    private var continuation: CheckedContinuation<Int?, Never>?
    private var spaceObserver: SpaceChangeObserver?
    private var spaceChanges = 0

    init(cursor: NSCursor = .camera) {
        self.cursor = cursor
    }

    func run(with windows: [SCWindow]) async -> SCWindow? {
        setWindows(windows)

        let selectedIndex = await withCheckedContinuation { continuation in
            self.continuation = continuation
            show()
        }
        return selectedIndex.map { self.windows[$0] }
    }

    private func setWindows(_ windows: [SCWindow]) {
        self.windows = windows
        let primaryScreenHeight = ScreenGeometry.primaryScreenHeight
        frames = windows.map {
            ScreenGeometry.flipped($0.frame, primaryScreenHeight: primaryScreenHeight)
        }
    }

    static let activityDidChangeNotification = Notification.Name("PashariWindowSelectionActivityDidChange")

    static var isActive: Bool { activeSessions > 0 }

    private static var activeSessions = 0 {
        didSet { NotificationCenter.default.post(name: activityDidChangeNotification, object: nil) }
    }

    private func show() {
        Self.activeSessions += 1
        for screen in NSScreen.screens {
            let panel = OverlayPanel(screen: screen)
            let view = WindowSelectionView(frame: CGRect(origin: .zero, size: screen.frame.size), cursor: cursor)
            view.onPointerMove = { [weak self] in self?.updateHighlight() }
            view.onClick = { [weak self] in self?.click() }
            panel.onCancel = { [weak self] in self?.finish(with: nil) }
            view.onCancel = panel.onCancel

            panel.contentView = view
            panel.makeFirstResponder(view)
            panel.orderFrontRegardless()
            panels.append(panel)
            views.append(view)
        }

        OverlayPanel.focus(panels)
        updateHighlight()
        spaceObserver = SpaceChangeObserver { [weak self] in
            self?.spaceDidChange()
        }
        Log.selection.info("Window overlay shown on \(self.panels.count) screen(s), \(self.windows.count) window(s) to pick from")
    }

    private func spaceDidChange() {
        guard continuation != nil else { return }

        setWindows([])
        updateHighlight()
        spaceChanges += 1
        let change = spaceChanges

        Task {
            let windows = (try? await ScreenCapturer.selectableWindows()) ?? []
            guard continuation != nil, change == spaceChanges else { return }
            setWindows(windows)
            updateHighlight()
            OverlayPanel.focus(panels)
            Log.selection.info("Moved to another Space: \(windows.count) window(s) to pick from")
        }
    }

    private func updateHighlight() {
        highlightedIndex = Self.indexOfFrontmostFrame(at: NSEvent.mouseLocation, in: frames)
        let highlight = highlightedIndex.map { frames[$0] }

        for (panel, view) in zip(panels, views) {
            view.highlightFrame = highlight?.offsetBy(
                dx: -panel.frame.minX,
                dy: -panel.frame.minY
            )
        }
    }

    private func click() {
        guard let highlightedIndex else {
            Log.selection.info("Clicked outside every window: still waiting")
            return
        }
        finish(with: highlightedIndex)
    }

    private func finish(with result: Int?) {
        guard let continuation else { return }
        self.continuation = nil
        Log.selection.info("Window selection finished: \(result == nil ? "cancelled" : "selected", privacy: .public)")

        spaceObserver?.stop()
        spaceObserver = nil
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        views.removeAll()
        Self.activeSessions -= 1
        NSCursor.arrow.set()
        continuation.resume(returning: result)
    }

    static func indexOfFrontmostFrame(at point: CGPoint, in frames: [CGRect]) -> Int? {
        frames.firstIndex { NSMouseInRect(point, $0, false) }
    }
}
