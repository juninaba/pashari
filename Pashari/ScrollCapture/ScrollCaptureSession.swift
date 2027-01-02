import AppKit
import os
import ScreenCaptureKit

final class ScrollCaptureSession {
    private enum Ending {
        case done
        case cancelled
        case interrupted
        case failed(Error)
    }

    private var overlay: OverlayPanel?
    private var controls: ScrollCaptureControlPanel?
    private var lostNotice: LostNotice?
    private var overview: ScrollOverviewView?
    private var spaceObserver: SpaceChangeObserver?
    private var recorder: ScrollRecorder?
    private var areaSize = CGSize.zero
    private weak var pinController: PinnedScreenshotController?

    private var ending: Ending?
    private var continuation: CheckedContinuation<Ending, Never>?
    nonisolated private let pendingProgress = OSAllocatedUnfairLock<ScrollRecorder.Progress?>(initialState: nil)

    init(pinController: PinnedScreenshotController? = nil) {
        self.pinController = pinController
    }

    func run(_ selection: AreaSelection) async throws -> Screenshot? {
        let screen = selection.frozen.screen
        let area = selection.rect.snappedToPixels(scale: 1)
        guard area.width >= 1, area.height >= 1 else { return nil }
        areaSize = area.size
        let startedAt = Date()
        let areaOnScreen = CGRect(
            x: screen.frame.minX + area.minX,
            y: screen.frame.maxY - area.maxY,
            width: area.width,
            height: area.height
        )

        pinController?.showPins(avoiding: areaOnScreen)
        show(area, on: screen, areaOnScreen: areaOnScreen)
        defer {
            hide()
            pinController?.showPins(avoiding: nil)
        }

        let recorder = try await startRecording(area, on: screen)
        Log.capture.info("Scroll recording started")
        let ending = await waitForEnding()
        self.recorder = nil

        let image: CGImage
        switch ending {
        case .cancelled:
            await recorder.cancel()
            return nil
        case .interrupted:
            guard let result = await recorder.stop() else { return nil }
            image = result
        case .failed(let error):
            guard let result = await recorder.stop() else { throw error }
            image = result
        case .done:
            guard let result = await recorder.stop() else { return selection.screenshot }
            image = result
        }
        let width = CGFloat(image.width) / recorder.scale
        let height = CGFloat(image.height) / recorder.scale
        let screenFrame = CGRect(
            x: areaOnScreen.minX,
            y: areaOnScreen.maxY - height,
            width: width,
            height: height
        )
        return Screenshot(image: image, scale: recorder.scale, capturedAt: startedAt, screenFrame: screenFrame)
    }

    private func startRecording(_ area: CGRect, on screen: NSScreen) async throws -> ScrollRecorder {
        let content = try await ScreenCapturer.shareableContentListingPashari()
        guard
            let displayID = screen.displayID,
            let display = content.displays.first(where: { $0.displayID == displayID })
        else {
            throw CaptureError.displayNotFound
        }

        let recorder = ScrollRecorder(
            area: area,
            of: display,
            filter: ScreenCapturer.displayFilter(of: display, in: content),
            previewSize: controls?.previewSize ?? .zero,
            overviewSize: overview.map { ScrollOverviewView.stripRoom(in: $0.frame.size).size } ?? .zero,
            onProgress: { [weak self] progress in
                self?.enqueue(progress)
            },
            onFailure: { [weak self] error in
                Task { @MainActor in self?.end(.failed(error)) }
            }
        )
        self.recorder = recorder
        try await recorder.start()
        return recorder
    }

    nonisolated private func enqueue(_ progress: ScrollRecorder.Progress) {
        let needsDrain = pendingProgress.withLock { pending in
            let wasEmpty = pending == nil
            pending = progress
            return wasEmpty
        }
        guard needsDrain else { return }
        Task { @MainActor [weak self] in
            self?.drainPendingProgress()
        }
    }

    private func drainPendingProgress() {
        guard let progress = pendingProgress.withLock({ pending in
            defer { pending = nil }
            return pending
        }) else { return }
        update(progress)
    }

    private func update(_ progress: ScrollRecorder.Progress) {
        guard ending == nil, let recorder else { return }
        controls?.show(
            size: CGSize(width: areaSize.width, height: CGFloat(progress.pictureHeight) / recorder.scale),
            status: progress.isLost ? .lost : .recording,
            preview: progress.preview,
            scale: recorder.scale
        )
        if let overview = progress.overview {
            self.overview?.show(overview, scale: recorder.scale)
        }
        lostNotice?.update(isLost: progress.isLost)
        if progress.isFull {
            Log.capture.info("Scroll capture reached the height limit")
            end(.done)
        }
    }

    private func end(_ ending: Ending) {
        guard self.ending == nil else { return }
        self.ending = ending
        pendingProgress.withLock { $0 = nil }
        lostNotice?.stop()
        overview?.stop()
        controls?.disableButtons()
        continuation?.resume(returning: ending)
        continuation = nil
    }

    private func waitForEnding() async -> Ending {
        if let ending { return ending }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    private func show(_ area: CGRect, on screen: NSScreen, areaOnScreen: CGRect) {
        let overlay = OverlayPanel(screen: screen)
        overlay.ignoresMouseEvents = true
        let areaView = RecordedAreaOverlayView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            area: area
        )
        let lostNoticeView = LostNoticeView(
            frame: areaView.bounds,
            area: area,
            topInset: screen.safeAreaInsets.top
        )
        areaView.addSubview(lostNoticeView)
        var room = screen.frame
        room.size.height -= screen.safeAreaInsets.top
        let (controls, overviewFrame) = Self.makeControls(
            nextTo: areaOnScreen,
            in: screen.visibleFrame.intersection(room)
        )
        if let overviewFrame {
            let frame = overviewFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
            let overview = ScrollOverviewView(
                frame: CGRect(
                    x: frame.minX,
                    y: screen.frame.height - frame.maxY,
                    width: frame.width,
                    height: frame.height
                ),
                pictureWidth: area.width
            )
            areaView.addSubview(overview, positioned: .below, relativeTo: lostNoticeView)
            lostNoticeView.overviewFrame = overview.frame
            self.overview = overview
        }
        overlay.contentView = areaView
        overlay.onCancel = { [weak self] in self?.end(.interrupted) }
        overlay.orderFrontRegardless()
        self.overlay = overlay
        let lostNotice = LostNotice(view: lostNoticeView)
        lostNotice.onChange = { [weak self] in self?.overview?.setLost($0) }
        self.lostNotice = lostNotice

        controls.onDone = { [weak self] in self?.end(.done) }
        controls.onCancel = { [weak self] in self?.end(.cancelled) }
        controls.show(size: area.size, status: .preparing)
        controls.orderFrontRegardless()
        controls.makeKey()
        self.controls = controls
        lostNoticeView.bar = controls

        spaceObserver = SpaceChangeObserver { [weak self] in
            self?.controls?.makeKey()
        }
    }

    static func makeControls(
        nextTo area: CGRect,
        in visibleFrame: CGRect
    ) -> (controls: ScrollCaptureControlPanel, overviewFrame: CGRect?) {
        func place(_ controls: ScrollCaptureControlPanel) {
            let frame = ControlBarPlacement.frame(ofSize: controls.frame.size, nextTo: area, in: visibleFrame)
            controls.setFrame(frame, display: false)
        }
        let compact = ScrollCaptureControlPanel(showsPreview: false)
        place(compact)
        if let frame = ScrollOverviewPlacement.frame(nextTo: area, avoiding: compact.frame, in: visibleFrame) {
            return (compact, frame)
        }
        let withPreview = ScrollCaptureControlPanel()
        place(withPreview)
        return (withPreview, nil)
    }

    private func hide() {
        spaceObserver?.stop()
        spaceObserver = nil
        lostNotice?.stop()
        lostNotice = nil
        overview?.stop()
        overview = nil
        overlay?.orderOut(nil)
        overlay = nil
        controls?.orderOut(nil)
        controls = nil
    }
}
