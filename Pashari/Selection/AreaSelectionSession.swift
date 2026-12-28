import AppKit

struct AreaSelection {
    let frozen: FrozenScreen
    let rect: CGRect

    var screenshot: Screenshot? {
        frozen.screenshot.cropped(to: rect)
    }
}

final class AreaSelectionSession {
    private struct Overlay {
        let panel: OverlayPanel
        let backdrop: NSView
        let selectionView: AreaSelectionView
        var frozen: FrozenScreen
    }

    private var overlays: [Overlay] = []
    private var continuation: CheckedContinuation<AreaSelection?, Never>?
    private var spaceObserver: SpaceChangeObserver?
    private var spaceChanges = 0
    private var isCatchingUp = false

    func run(with frozenScreens: [FrozenScreen]) async -> AreaSelection? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            show(frozenScreens)
        }
    }

    private func show(_ frozenScreens: [FrozenScreen]) {
        for frozen in frozenScreens {
            let panel = OverlayPanel(screen: frozen.screen)
            let bounds = CGRect(origin: .zero, size: frozen.screen.frame.size)

            let backdrop = NSView(frame: bounds)
            backdrop.wantsLayer = true
            backdrop.layer?.contents = frozen.screenshot.image
            backdrop.layer?.contentsGravity = .resize

            let selectionView = AreaSelectionView(frame: bounds, scale: frozen.screenshot.scale)
            selectionView.autoresizingMask = [.width, .height]
            let index = overlays.count
            selectionView.onSelect = { [weak self] rect in
                self?.select(rect, onScreenAt: index)
            }
            panel.onCancel = { [weak self] in
                self?.finish(with: nil)
            }
            selectionView.onCancel = panel.onCancel
            backdrop.addSubview(selectionView)

            panel.contentView = backdrop
            panel.makeFirstResponder(selectionView)
            panel.orderFrontRegardless()
            overlays.append(
                Overlay(panel: panel, backdrop: backdrop, selectionView: selectionView, frozen: frozen)
            )
        }

        OverlayPanel.focus(overlays.map(\.panel))
        spaceObserver = SpaceChangeObserver { [weak self] in
            self?.spaceDidChange()
        }
        Log.selection.info("Area overlay shown on \(self.overlays.count) screen(s)")
    }

    private func select(_ rect: CGRect, onScreenAt index: Int) {
        guard !isCatchingUp else {
            overlays[index].selectionView.clearSelection()
            return
        }
        finish(with: AreaSelection(frozen: overlays[index].frozen, rect: rect))
    }

    private func spaceDidChange() {
        guard continuation != nil else { return }

        isCatchingUp = true
        for overlay in overlays {
            overlay.backdrop.layer?.contents = nil
        }
        spaceChanges += 1
        let change = spaceChanges

        Task {
            let frozenScreens = (try? await ScreenCapturer.captureAllDisplays()) ?? []
            guard continuation != nil, change == spaceChanges else { return }
            guard replaceFrozenScreens(with: frozenScreens) else {
                Log.selection.error("The screens could not be captured again after a Space change")
                finish(with: nil)
                return
            }
            isCatchingUp = false
            OverlayPanel.focus(overlays.map(\.panel))
            Log.selection.info("Moved to another Space: screens captured again")
        }
    }

    private func replaceFrozenScreens(with frozenScreens: [FrozenScreen]) -> Bool {
        for index in overlays.indices {
            let displayID = overlays[index].frozen.screen.displayID
            guard let frozen = frozenScreens.first(where: { $0.screen.displayID == displayID }) else {
                return false
            }
            overlays[index].frozen = frozen
            overlays[index].backdrop.layer?.contents = frozen.screenshot.image
        }
        return true
    }

    private func finish(with result: AreaSelection?) {
        guard let continuation else { return }
        self.continuation = nil
        Log.selection.info("Area selection finished: \(result == nil ? "cancelled" : "selected", privacy: .public)")

        spaceObserver?.stop()
        spaceObserver = nil
        overlays.forEach { $0.panel.orderOut(nil) }
        overlays.removeAll()
        NSCursor.arrow.set()
        continuation.resume(returning: result)
    }
}
