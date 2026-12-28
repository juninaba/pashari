import AppKit
import Observation
import SwiftUI

@Observable
final class FirstLaunchGuideModel {
    var step = FirstLaunchStep.permission
    var hasAskedForPermission = false
}

final class FirstLaunchGuideController: NSObject, NSWindowDelegate {
    struct Environment {
        var isGranted: () -> Bool = { ScreenRecordingPermission.isGranted }
        var hasAsked: () -> Bool = { ScreenRecordingPermission.hasAsked }
        var askForPermission: () -> Void = { _ = ScreenRecordingPermission.ensureGranted() }
        var stopAskingForPermission: () -> Void = { PermissionGuideController.shared.close() }
        var reopenPashari: () -> Void = { AppRelaunch.quitAndReopen() }
        var activatePashari: () -> Void = { NSApp.activate() }
    }

    private enum Trip {
        case none, sent, there
    }

    let model = FirstLaunchGuideModel()
    private(set) var window: NSWindow?

    private let progress: FirstLaunchProgress
    private let environment: Environment
    private let conflicts: ShortcutConflicts
    private var takeScreenshot: () -> Void = {}
    private var permissionWatch: Task<Void, Never>?
    private var trip = Trip.none
    private var isCapturing = false
    private var hasNewThumbnail = false

    var isUnfinished: Bool { progress.step != nil }

    init(
        progress: FirstLaunchProgress = FirstLaunchProgress(),
        environment: Environment = Environment(),
        conflicts: ShortcutConflicts = ShortcutConflicts()
    ) {
        self.progress = progress
        self.environment = environment
        self.conflicts = conflicts
        super.init()
        conflicts.isShown = { [weak self] in self?.window != nil }
        conflicts.onOpenMacOSShortcuts = { [weak self] in self?.trip = .sent }
    }

    func follow(_ captureCoordinator: CaptureCoordinator) {
        guard isUnfinished else { return }
        takeScreenshot = { [weak captureCoordinator] in captureCoordinator?.captureArea() }
        captureCoordinator.onCaptureBegin = { [weak self] in self?.captureDidBegin() }
        captureCoordinator.onNewThumbnail = { [weak self] in self?.hasNewThumbnail = true }
        captureCoordinator.onCaptureEnd = { [weak self] in self?.captureDidEnd() }
    }

    func show() {
        guard let step = progress.step, !isCapturing, NSApp.modalWindow == nil else { return }
        if window == nil {
            model.step = step
            checkPermission()
            conflicts.refresh()
            window = makeWindow()
            watchForPermission()
            NSWorkspace.shared.notificationCenter.addObserver(
                self,
                selector: #selector(anAppDidActivate(_:)),
                name: NSWorkspace.didActivateApplicationNotification,
                object: nil
            )
            Log.guide.info("First launch guide opened at \(self.model.step.rawValue, privacy: .public)")
        }
        environment.activatePashari()
        window?.makeKeyAndOrderFront(nil)
    }

    func askForPermission() {
        trip = .sent
        environment.askForPermission()
        checkPermission()
    }

    func goOn() {
        switch model.step {
        case .permission: go(to: .shortcuts)
        case .shortcuts: go(to: .capture)
        case .capture: finish()
        }
    }

    func takeFirstScreenshot() {
        if environment.isGranted() {
            takeScreenshot()
        } else {
            go(to: .permission)
        }
    }

    func finish() {
        leavePermissionStep()
        progress.finish()
        permissionWatch?.cancel()
        permissionWatch = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        window?.close()
        window = nil
        Log.guide.info("First launch guide is over")
    }

    private func go(to step: FirstLaunchStep) {
        leavePermissionStep()
        progress.save(step)
        model.step = step
        if step == .shortcuts {
            conflicts.refresh()
        }
        watchForPermission()
    }

    private func leavePermissionStep() {
        guard model.step == .permission else { return }
        environment.stopAskingForPermission()
        if trip == .sent {
            trip = .none
        }
    }

    private func checkPermission() {
        model.hasAskedForPermission = environment.hasAsked()
        if model.step == .permission, environment.isGranted() {
            go(to: .shortcuts)
        }
    }

    private func watchForPermission() {
        permissionWatch?.cancel()
        guard model.step == .permission else { return }
        permissionWatch = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                checkPermission()
            }
        }
    }

    private func captureDidBegin() {
        isCapturing = true
        hasNewThumbnail = false
        guard let window else { return }
        window.orderOut(nil)
        // Without this, the window can still be on screen when the picture is taken.
        CATransaction.flush()
    }

    private func captureDidEnd() {
        isCapturing = false
        guard window != nil else { return }
        if hasNewThumbnail, model.step == .capture {
            finish()
        } else {
            bringBack()
        }
    }

    @objc private func anAppDidActivate(_ notification: Notification) {
        guard
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        appDidActivate(app.bundleIdentifier, isOrdinary: app.activationPolicy == .regular)
    }

    /// The password prompt in System Settings is not an ordinary app.
    func appDidActivate(_ bundleIdentifier: String?, isOrdinary: Bool) {
        if bundleIdentifier == SystemSettingsWindow.bundleIdentifier {
            if trip == .sent {
                trip = .there
            }
        } else if trip == .there, isOrdinary || bundleIdentifier == Bundle.main.bundleIdentifier {
            trip = .none
            checkPermission()
            bringBack()
        }
    }

    private func bringBack() {
        guard let window, !isCapturing else { return }
        if NSApp.isActive {
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
            NSAccessibility.post(
                element: NSApp as Any,
                notification: .announcementRequested,
                userInfo: [.announcement: window.title]
            )
        }
    }

    private func makeWindow() -> NSWindow {
        let view = FirstLaunchGuideView(
            model: model,
            conflicts: conflicts,
            askForPermission: { [weak self] in self?.askForPermission() },
            reopenPashari: { [weak self] in self?.environment.reopenPashari() },
            goOn: { [weak self] in self?.goOn() },
            takeScreenshot: { [weak self] in self?.takeFirstScreenshot() },
            onResize: { [weak self] in self?.fitWindow() }
        )
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = String(localized: "Welcome to Pashari")
        window.styleMask = [.titled, .closable]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = EditorStyle.header
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.collectionBehavior = .moveToActiveSpace
        window.delegate = self

        let screen = NSScreen.underMouse ?? NSScreen.main
        SettingsWindowController.fit(window, in: screen?.visibleFrame)
        if let screen {
            window.center(on: screen)
        }
        return window
    }

    private func fitWindow() {
        guard let window else { return }
        SettingsWindowController.fit(window, in: window.screen?.visibleFrame)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        finish()
        return false
    }
}
