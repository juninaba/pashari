import AppKit
import Testing

@testable import Pashari

@MainActor
@Suite(.serialized)
struct CaptureCoordinatorTests {
    @Test func aModalDialogBlocksAllCaptureModesUntilItCloses() throws {
        var permissionChecks = 0
        let coordinator = CaptureCoordinator(thumbnailController: ThumbnailController()) {
            permissionChecks += 1
            return false
        }
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: .titled,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }

        do {
            let session = NSApp.beginModalSession(for: window)
            defer { NSApp.endModalSession(session) }
            NSApp.runModalSession(session)
            try #require(NSApp.modalWindow === window)

            coordinator.captureArea()
            coordinator.captureText()
            coordinator.captureWindow()
            coordinator.captureFullscreen()
            coordinator.recordArea()
            coordinator.recordWindow()
            coordinator.recordFullscreen()
            #expect(permissionChecks == 0)
        }

        coordinator.captureFullscreen()
        #expect(permissionChecks == 1)
    }

    @Test func anExistingOverlayRemainsEligibleForInputDuringAModalSession() throws {
        let screen = try #require(NSScreen.main)
        let overlay = OverlayPanel(screen: screen)
        overlay.setFrame(CGRect(x: 100, y: 100, width: 180, height: 100), display: false)
        overlay.orderFrontRegardless()
        defer { overlay.orderOut(nil) }

        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: .titled,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let modal = NSApp.beginModalSession(for: window)
        defer {
            NSApp.endModalSession(modal)
            window.orderOut(nil)
        }
        NSApp.runModalSession(modal)
        try #require(NSApp.modalWindow === window)
        // AppKit uses this capability to route mouse and keyboard events
        // outside the modal window. Synthetic postEvent clicks don't reliably
        // pass through that system routing in an XCTest host.
        #expect(overlay.worksWhenModal)
    }

    @Test func aRequestWhileThePermissionAlertIsOpenIsIgnored() {
        let state = AlertState()
        let coordinator = CaptureCoordinator(thumbnailController: ThumbnailController()) {
            state.checks += 1
            // The alert is open, and the user presses the hotkey again.
            if state.checks == 1 {
                state.coordinator?.captureFullscreen()
            }
            return false
        }
        state.coordinator = coordinator

        coordinator.captureFullscreen()
        #expect(state.checks == 1)

        coordinator.captureFullscreen()
        #expect(state.checks == 2)
    }

    @Test func onlyACaptureThatEndsInAScreenshotPlaysTheShutterSound() async throws {
        let thumbnails = ThumbnailController()
        defer {
            while let card = thumbnails.cards.first { card.onClose?() }
        }
        var plays = 0
        let coordinator = CaptureCoordinator(
            thumbnailController: thumbnails,
            ensurePermission: { true },
            playShutterSound: { plays += 1 }
        )

        let cancelled = try #require(coordinator.run { nil })
        await cancelled.value
        #expect(plays == 0)

        let taken = try #require(coordinator.run {
            Screenshot(image: TestImages.make(width: 20, height: 10), scale: 1, capturedAt: Date())
        })
        await taken.value
        #expect(thumbnails.pendingCount == 1)
        #expect(plays == 1)
    }

    @Test func textCaptureCopiesOnlyPlainTextWithoutCreatingAThumbnail() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        try Clipboard.copy(pngData: Data([0]), to: pasteboard)
        let thumbnails = ThumbnailController(pasteboard: pasteboard)
        var plays = 0
        var feedback: [TextCaptureFeedback] = []
        let coordinator = CaptureCoordinator(
            thumbnailController: thumbnails,
            ensurePermission: { true },
            playShutterSound: { plays += 1 }
        )

        let task = try #require(coordinator.runTextCapture(
            readCodes: { _ in [] },
            recognize: { _ in "Hello\nこんにちは" },
            copyText: { Clipboard.copy(text: $0, to: pasteboard) },
            showFeedback: { feedback.append($0) }
        ) { sampleScreenshot })
        await task.value

        #expect(pasteboard.pasteboardItems?.map(\.types) == [[.string]])
        #expect(pasteboard.string(forType: .string) == "Hello\nこんにちは")
        #expect(thumbnails.pendingCount == 0)
        #expect(plays == 0)
        #expect(feedback == [.copied])
    }

    @Test(arguments: [nil, .noText, .captureFailed, .recognitionFailed] as [TextCaptureFeedback?])
    func textCapturePreservesClipboardWhenNoTextIsCopied(outcome: TextCaptureFeedback?) async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        try Clipboard.copy(pngData: Data([0]), to: pasteboard)
        let originalChangeCount = pasteboard.changeCount
        let coordinator = CaptureCoordinator(
            thumbnailController: ThumbnailController(pasteboard: pasteboard),
            ensurePermission: { true }
        )
        var feedback: [TextCaptureFeedback] = []

        let task = try #require(coordinator.runTextCapture(
            readCodes: { _ in [] },
            recognize: { _ in
                #expect(outcome == .noText || outcome == .recognitionFailed)
                if outcome == .recognitionFailed { throw CaptureError.displayNotFound }
                return nil
            },
            copyText: { Clipboard.copy(text: $0, to: pasteboard) },
            showFeedback: { feedback.append($0) }
        ) {
            if outcome == .captureFailed { throw CaptureError.displayNotFound }
            return outcome == nil ? nil : sampleScreenshot
        })
        await task.value

        #expect(pasteboard.changeCount == originalChangeCount)
        #expect(feedback == (outcome.map { [$0] } ?? []))
    }

    @Test func textCaptureReportsACopyFailure() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let coordinator = CaptureCoordinator(
            thumbnailController: ThumbnailController(pasteboard: pasteboard),
            ensurePermission: { true }
        )
        var feedback: [TextCaptureFeedback] = []
        let task = try #require(coordinator.runTextCapture(
            readCodes: { _ in [] },
            recognize: { _ in "Hello" },
            copyText: { _ in false },
            showFeedback: { feedback.append($0) }
        ) { sampleScreenshot })
        await task.value

        #expect(feedback == [.copyFailed])
    }

    @Test(arguments: [
        (["https://example.com/menu"], TextCaptureFeedback.codesCopied(count: 1, link: URL(string: "https://example.com/menu"))),
        (["WIFI:T:WPA;S:Cafe;P:secret;;"], .codesCopied(count: 1, link: nil)),
        (["https://example.com/a", "https://example.com/b"], .codesCopied(count: 2, link: nil)),
    ])
    func textCaptureCopiesQRCodesInsteadOfText(codes: [String], expected: TextCaptureFeedback) async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let coordinator = CaptureCoordinator(
            thumbnailController: ThumbnailController(pasteboard: pasteboard),
            ensurePermission: { true }
        )
        var feedback: [TextCaptureFeedback] = []
        let task = try #require(coordinator.runTextCapture(
            readCodes: { _ in codes },
            recognize: { _ in
                Issue.record("The text around a QR code was read")
                return nil
            },
            showFeedback: { feedback.append($0) }
        ) { sampleScreenshot })
        await task.value

        #expect(pasteboard.string(forType: .string) == codes.joined(separator: "\n"))
        #expect(feedback == [expected])
    }

    @Test func aQRCodeThatCannotBeCopiedOffersNoLink() async throws {
        let coordinator = CaptureCoordinator(thumbnailController: ThumbnailController(), ensurePermission: { true })
        var feedback: [TextCaptureFeedback] = []
        let task = try #require(coordinator.runTextCapture(
            readCodes: { _ in ["https://example.com"] },
            copyText: { _ in false },
            showFeedback: { feedback.append($0) }
        ) { sampleScreenshot })
        await task.value

        #expect(feedback == [.copyFailed])
    }

    @Test func textCaptureStillReadsTextWhenReadingQRCodesFails() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let coordinator = CaptureCoordinator(
            thumbnailController: ThumbnailController(pasteboard: pasteboard),
            ensurePermission: { true }
        )
        var feedback: [TextCaptureFeedback] = []
        let task = try #require(coordinator.runTextCapture(
            readCodes: { _ in throw CaptureError.displayNotFound },
            recognize: { _ in "Hello" },
            showFeedback: { feedback.append($0) }
        ) { sampleScreenshot })
        await task.value

        #expect(pasteboard.string(forType: .string) == "Hello")
        #expect(feedback == [.copied])
    }

    @Test func aNewerClipboardRequestSupersedesAQRCode() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let thumbnails = ThumbnailController(pasteboard: pasteboard)
        let coordinator = CaptureCoordinator(thumbnailController: thumbnails, ensurePermission: { true })
        let originalChangeCount = pasteboard.changeCount
        let task = try #require(coordinator.runTextCapture(
            readCodes: { _ in
                _ = await thumbnails.beginClipboardRequest()
                return ["https://example.com"]
            },
            showFeedback: { Issue.record("Unexpected feedback: \($0)") }
        ) { sampleScreenshot })
        await task.value

        #expect(pasteboard.changeCount == originalChangeCount)
    }

    @Test func areaTextCaptureAndThumbnailCopyTextShareClipboardRequestOrdering() async throws {
        let storage = try TestStorage()
        defer { storage.remove() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        var finished = false
        var areaContinuations: [CheckedContinuation<String?, Error>] = []
        var thumbnailContinuations: [CheckedContinuation<String?, Error>] = []
        var areaFeedback: [TextCaptureFeedback] = []
        var thumbnailFeedback: [TextCaptureFeedback] = []
        var runningTasks: [Task<Void, Never>] = []

        let thumbnails = ThumbnailController(
            storage: storage.storage,
            showError: { error, _ in Issue.record(error) },
            pasteboard: pasteboard,
            recognizeText: { _ in
                try await withCheckedThrowingContinuation { continuation in
                    if finished {
                        continuation.resume(returning: nil)
                    } else {
                        thumbnailContinuations.append(continuation)
                    }
                }
            },
            showTextFeedback: { thumbnailFeedback.append($0) }
        )
        let coordinator = CaptureCoordinator(thumbnailController: thumbnails, ensurePermission: { true })
        thumbnails.show(sampleScreenshot)
        let card = try #require(thumbnails.cards.first)
        let buttons = { card.subviews.flatMap(\.subviews).compactMap { $0 as? ThumbnailButton } }

        func cleanup() async {
            finished = true
            let pendingArea = areaContinuations
            areaContinuations.removeAll()
            for continuation in pendingArea {
                continuation.resume(returning: nil)
            }
            let pendingThumb = thumbnailContinuations
            thumbnailContinuations.removeAll()
            for continuation in pendingThumb {
                continuation.resume(returning: nil)
            }
            for task in runningTasks {
                await task.value
            }
            for _ in 0..<200 where !buttons().allSatisfy({ $0.isEnabled }) {
                try? await Task.sleep(for: .milliseconds(10))
            }
            for openCard in thumbnails.cards {
                openCard.onClose?()
            }
        }

        do {
            // 1. Area text capture starts first, then thumbnail Copy Text starts and waits.
            // Completing the older area OCR before the newer thumbnail OCR writes must be
            // blocked by the shared request ID alone (pasteboard.changeCount is still unchanged).
            let initialChangeCount = pasteboard.changeCount
            let areaTask = try #require(coordinator.runTextCapture(
                readCodes: { _ in [] },
                recognize: { _ in
                    try await withCheckedThrowingContinuation { continuation in
                        if finished {
                            continuation.resume(returning: nil)
                        } else {
                            areaContinuations.append(continuation)
                        }
                    }
                },
                showFeedback: { areaFeedback.append($0) }
            ) { sampleScreenshot })
            runningTasks.append(areaTask)

            for _ in 0..<200 where areaContinuations.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(areaContinuations.count == 1)

            card.onCopyText?()
            for _ in 0..<200 where thumbnailContinuations.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(thumbnailContinuations.count == 1)
            #expect(pasteboard.changeCount == initialChangeCount)

            areaContinuations.removeFirst().resume(returning: "Stale area text")
            await areaTask.value
            #expect(pasteboard.changeCount == initialChangeCount)
            #expect(pasteboard.string(forType: .string) == nil)
            #expect(areaFeedback.isEmpty)

            thumbnailContinuations.removeFirst().resume(returning: "Thumbnail text")
            for _ in 0..<200 where thumbnailFeedback.isEmpty || !buttons().allSatisfy({ $0.isEnabled }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(thumbnailFeedback == [.copied])
            #expect(pasteboard.string(forType: .string) == "Thumbnail text")

            // 2. Thumbnail Copy Text starts first, then area text capture starts and waits.
            // Completing the older thumbnail OCR before the newer area OCR writes must also be
            // blocked by the shared request ID alone.
            let changeCountBeforeCase2 = pasteboard.changeCount
            card.onCopyText?()
            for _ in 0..<200 where thumbnailContinuations.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(thumbnailContinuations.count == 1)

            let newerAreaTask = try #require(coordinator.runTextCapture(
                readCodes: { _ in [] },
                recognize: { _ in
                    try await withCheckedThrowingContinuation { continuation in
                        if finished {
                            continuation.resume(returning: nil)
                        } else {
                            areaContinuations.append(continuation)
                        }
                    }
                },
                showFeedback: { areaFeedback.append($0) }
            ) { sampleScreenshot })
            runningTasks.append(newerAreaTask)
            for _ in 0..<200 where areaContinuations.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(areaContinuations.count == 1)
            #expect(pasteboard.changeCount == changeCountBeforeCase2)

            thumbnailContinuations.removeFirst().resume(returning: "Stale thumbnail text")
            for _ in 0..<200 where !buttons().allSatisfy({ $0.isEnabled }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(pasteboard.changeCount == changeCountBeforeCase2)
            #expect(pasteboard.string(forType: .string) == "Thumbnail text")
            #expect(thumbnailFeedback == [.copied])

            areaContinuations.removeFirst().resume(returning: "Newer area text")
            await newerAreaTask.value
            #expect(pasteboard.string(forType: .string) == "Newer area text")
            #expect(areaFeedback == [.copied])

            // 3. Cancelling area text capture does not supersede an in-flight thumbnail Copy Text.
            card.onCopyText?()
            for _ in 0..<200 where thumbnailContinuations.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(thumbnailContinuations.count == 1)

            let cancelledAreaTask = try #require(coordinator.runTextCapture(
                readCodes: { _ in [] },
                recognize: { _ in "Never" },
                showFeedback: { areaFeedback.append($0) }
            ) { nil })
            runningTasks.append(cancelledAreaTask)
            await cancelledAreaTask.value

            thumbnailContinuations.removeFirst().resume(returning: "Kept thumbnail text")
            for _ in 0..<200 where thumbnailFeedback.count < 2 || !buttons().allSatisfy({ $0.isEnabled }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(pasteboard.string(forType: .string) == "Kept thumbnail text")
            #expect(thumbnailFeedback == [.copied, .copied])
            #expect(areaFeedback == [.copied])
        } catch {
            await cleanup()
            throw error
        }
        await cleanup()
    }

    private var sampleScreenshot: Screenshot {
        Screenshot(image: TestImages.make(width: 20, height: 10), scale: 1, capturedAt: Date())
    }

    private final class AlertState {
        var checks = 0
        weak var coordinator: CaptureCoordinator?
    }
}
