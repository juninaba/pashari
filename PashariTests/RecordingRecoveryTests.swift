import AppKit
import AVFoundation
import Testing

@testable import Pashari

@MainActor
struct RecordingRecoveryTests {
    @Test func aFinishedRecordingSaysHowLargeAndHowLongItIs() async throws {
        let url = try TestVideos.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try await TestVideos.makeMP4(at: url, width: 320, height: 200, frames: [(.blue, 0), (.red, 1)], end: 2.5)

        let info = try #require(RecordingFileInfo(contentsOf: url))

        #expect(info.pixelSize == CGSize(width: 320, height: 200))
        #expect(abs(info.duration - 2.5) < 0.01)
    }

    @Test func aTrimmedRecordingSaysHowLongItIsNow() async throws {
        let url = try TestVideos.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try await TestVideos.makeMP4(at: url, frames: [(.blue, 0), (.red, 1)], end: 2)
        try await RecordingFiles.trim(url, to: CMTimeRange(
            start: CMTime(value: 300, timescale: 600),
            end: CMTime(value: 900, timescale: 600)
        ))

        let info = try #require(RecordingFileInfo(contentsOf: url))

        #expect(abs(info.duration - 1) < 0.01)
    }

    @Test func aRecordingCutShortIsNotTakenForOne() async throws {
        let url = try TestVideos.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try await TestVideos.makeMP4(at: url, frames: [(.blue, 0), (.red, 1)], end: 2)
        let data = try Data(contentsOf: url)
        let start = try #require(data.range(of: Data("moov".utf8))).lowerBound - 4
        // Its index missing, as when recording was cut short.
        try (data[..<start] + data[(start + 8)...]).write(to: url)

        #expect(RecordingFileInfo(contentsOf: url) == nil)
        try Data("not a video".utf8).write(to: url)
        #expect(RecordingFileInfo(contentsOf: url) == nil)
    }

    @Test func aFinishedRecordingOfAnInterruptedRunCanBeRestored() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try await writeRecordingAndReleaseRun(root: root, end: 1.5)

        let storage = CaptureStorage(rootDirectory: root)
        var restored: PendingCapture?
        try storage.withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(files.map(\.lastPathComponent) == [file.lastPathComponent])
            restored = try PendingCapture(restoring: try #require(files.first), storage: storage, screenScale: 2)
        }

        let capture = try #require(restored)
        #expect(capture.kind == .recording(duration: 1.5, format: .mp4))
        #expect(capture.pointSize == CGSize(width: 32, height: 24))
        #expect(capture.readyFileURL?.lastPathComponent == file.lastPathComponent)
        storage.removeFiles()
    }

    @Test func aRecordingCutShortIsRemovedInsteadOfOffered() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try await writeRecordingAndReleaseRun(root: root, end: 1)
        // What AVFoundation leaves while it writes: an empty file where the
        // recording goes, and the media next to it.
        try Data().write(to: file)
        try Data(repeating: 1, count: 100).write(to: file.deletingLastPathComponent().appending(path: file.lastPathComponent + ".sb-1234"))

        let storage = CaptureStorage(rootDirectory: root)
        try storage.withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(files.isEmpty)
        }

        #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))
    }

    @Test func aFinishedGIFRecordingWithSiblingMP4RestoresOnceAsPlayableGIF() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let (mp4, gif) = try await writeGIFRecordingAndReleaseRun(root: root, end: 1.5)

        let storage = CaptureStorage(rootDirectory: root)
        var restored: PendingCapture?
        try storage.withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(files.map(\.lastPathComponent) == [gif.lastPathComponent])
            restored = try PendingCapture(restoring: try #require(files.first), storage: storage, screenScale: 2)
        }

        let capture = try #require(restored)
        #expect(!FileManager.default.fileExists(atPath: gif.deletingLastPathComponent().path))
        #expect(capture.kind == .recording(duration: 1.5, format: .gif))
        #expect(capture.pointSize == CGSize(width: 32, height: 24))
        #expect(capture.readyFileURL?.lastPathComponent == gif.lastPathComponent)
        #expect(capture.recording?.format == .gif)
        #expect(capture.recording?.url.lastPathComponent == mp4.lastPathComponent)
        #expect(FileManager.default.fileExists(atPath: try #require(capture.recording).url.path))
        storage.removeFiles()
    }

    @Test func aStandaloneGIFWithoutSiblingMP4RestoresWithoutPlayAndStillBuildsThumbnail() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let (mp4, gif) = try await writeGIFRecordingAndReleaseRun(root: root, end: 1.0)
        try FileManager.default.removeItem(at: mp4)

        let storage = CaptureStorage(rootDirectory: root)
        var restored: PendingCapture?
        try storage.withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(files.map(\.lastPathComponent) == [gif.lastPathComponent])
            restored = try PendingCapture(restoring: try #require(files.first), storage: storage, screenScale: 2)
        }

        let capture = try #require(restored)
        #expect(capture.recordingFormat == .gif)
        #expect(capture.recording == nil)
        let thumb = try await capture.thumbnail(maxPixelSize: 64)
        #expect(thumb.width > 0 && thumb.height > 0)
        storage.removeFiles()
    }

    @Test func aCorruptGIFBesideAValidMP4RecoversTheMP4() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let (mp4, gif) = try await writeGIFRecordingAndReleaseRun(root: root, end: 1.0)
        try Data("GIF89a-corrupt".utf8).write(to: gif)

        let storage = CaptureStorage(rootDirectory: root)
        try storage.withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(files.map(\.lastPathComponent) == [mp4.lastPathComponent])
        }
        #expect(!FileManager.default.fileExists(atPath: gif.path))
    }

    @Test func discardingAGIFRecordingAlsoRemovesItsSiblingMP4() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let (mp4, gif) = try await writeGIFRecordingAndReleaseRun(root: root, end: 1.0)

        let storage = CaptureStorage(rootDirectory: root)
        try storage.withInterruptedFiles(includeLegacy: { false }) { files in
            try storage.discard(try #require(files.first))
        }

        #expect(!FileManager.default.fileExists(atPath: gif.path))
        #expect(!FileManager.default.fileExists(atPath: mp4.path))
    }

    @Test func aFinishedGIFRecordingWithDSStoreRestoresAtomicallyAndWithExtraFilesKeepsThem() async throws {
        // .DS_Store still uses the atomic whole-folder move.
        do {
            let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let (mp4, gif) = try await writeGIFRecordingAndReleaseRun(root: root, end: 1.0)
            let oldFolder = gif.deletingLastPathComponent()
            try Data("finder".utf8).write(to: oldFolder.appending(path: ".DS_Store"))

            let storage = CaptureStorage(rootDirectory: root)
            var restored: PendingCapture?
            try storage.withInterruptedFiles(includeLegacy: { false }) { files in
                restored = try PendingCapture(restoring: try #require(files.first), storage: storage, screenScale: 2)
            }

            let capture = try #require(restored)
            #expect(!FileManager.default.fileExists(atPath: oldFolder.path))
            #expect(capture.readyFileURL?.lastPathComponent == gif.lastPathComponent)
            #expect(capture.recording?.url.lastPathComponent == mp4.lastPathComponent)
            storage.removeFiles()
        }

        // Unrelated user files stay untouched while GIF and sibling MP4 are restored together.
        do {
            let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let (mp4, gif) = try await writeGIFRecordingAndReleaseRun(root: root, end: 1.0)
            let oldFolder = gif.deletingLastPathComponent()
            let note = oldFolder.appending(path: "notes.txt")
            try Data("keep".utf8).write(to: note)

            let storage = CaptureStorage(rootDirectory: root)
            var restored: PendingCapture?
            try storage.withInterruptedFiles(includeLegacy: { false }) { files in
                restored = try PendingCapture(restoring: try #require(files.first), storage: storage, screenScale: 2)
            }

            let capture = try #require(restored)
            #expect(FileManager.default.fileExists(atPath: note.path))
            #expect(!FileManager.default.fileExists(atPath: gif.path))
            #expect(!FileManager.default.fileExists(atPath: mp4.path))
            #expect(capture.readyFileURL?.lastPathComponent == gif.lastPathComponent)
            #expect(capture.recording?.url.lastPathComponent == mp4.lastPathComponent)
            #expect(FileManager.default.fileExists(atPath: try #require(capture.recording).url.path))
            storage.removeFiles()
        }
    }

    @Test func interruptedDropCleanupRemovesDeliveredGIFAndSurvivingSiblingMP4() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let mp4: URL
        let gif: URL
        do {
            let run = CaptureStorage(rootDirectory: root)
            let folder = try run.makeCaptureDirectory()
            mp4 = folder.appending(path: ScreenshotWriter.fileName(capturedAt: Date(), pathExtension: "mp4"))
            try await TestVideos.makeMP4(at: mp4, frames: [(.blue, 0)], end: 1.0)
            gif = RecordingFiles.gifURL(for: mp4)
            try await RecordingFiles.exportGIF(mp4, to: gif)
            // Crash after recordDelivery(of: gif) but before deleting sibling MP4.
            run.recordDelivery(of: gif)
            withExtendedLifetime(run) {}
        }

        let next = CaptureStorage(rootDirectory: root)
        try next.withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(files.isEmpty)
        }
        next.removeFiles()

        #expect(!FileManager.default.fileExists(atPath: gif.path))
        #expect(!FileManager.default.fileExists(atPath: mp4.path))
        try CaptureStorage(rootDirectory: root).withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(files.isEmpty)
        }
    }

    @Test func interruptedHardLinkRestoreDeduplicatesWithinOneRunAndNeverHidesUndeletableDuplicates() async throws {
        // Simulate a crash inside the interrupted run after renaming the staging
        // folder into `isolated` and before removing the original links beside `notes.txt`.
        do {
            let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let (oldMP4, oldGIF) = try await writeGIFRecordingAndReleaseRun(root: root, end: 1.0)
            let oldFolder = oldGIF.deletingLastPathComponent()
            let oldRun = oldFolder.deletingLastPathComponent()
            let note = oldFolder.appending(path: "notes.txt")
            try Data("keep".utf8).write(to: note)
            let isolatedFolder = oldRun.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: isolatedFolder, withIntermediateDirectories: false)
            let isolatedGIF = isolatedFolder.appending(path: oldGIF.lastPathComponent)
            try FileManager.default.linkItem(at: oldGIF, to: isolatedGIF)
            try FileManager.default.linkItem(at: oldMP4, to: isolatedFolder.appending(path: oldMP4.lastPathComponent))

            let next = CaptureStorage(rootDirectory: root)
            var restored: PendingCapture?
            try next.withInterruptedFiles(includeLegacy: { false }) { files in
                #expect(files.count == 1)
                #expect(files.first?.standardizedFileURL.path == isolatedGIF.standardizedFileURL.path)
                restored = try PendingCapture(restoring: try #require(files.first), storage: next, screenScale: 2)
            }

            let capture = try #require(restored)
            #expect(capture.recording?.format == .gif)
            #expect(FileManager.default.fileExists(atPath: note.path))
            #expect(!FileManager.default.fileExists(atPath: oldGIF.path))
            #expect(!FileManager.default.fileExists(atPath: oldMP4.path))
            next.removeFiles()
        }

        // If the shared MP4 inode is immutable, neither copy's MP4 can be unlinked:
        // cleanup keeps both pairs intact and visible, and restore refuses to split
        // either hard-linked copy into the active run.
        do {
            let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let (oldMP4, oldGIF) = try await writeGIFRecordingAndReleaseRun(root: root, end: 1.0)
            let oldFolder = oldGIF.deletingLastPathComponent()
            let oldRun = oldFolder.deletingLastPathComponent()
            try Data("keep".utf8).write(to: oldFolder.appending(path: "notes.txt"))
            let isolatedFolder = oldRun.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: isolatedFolder, withIntermediateDirectories: false)
            let isolatedGIF = isolatedFolder.appending(path: oldGIF.lastPathComponent)
            try FileManager.default.linkItem(at: oldGIF, to: isolatedGIF)
            try FileManager.default.linkItem(at: oldMP4, to: isolatedFolder.appending(path: oldMP4.lastPathComponent))
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: oldMP4.path)
            defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: oldMP4.path) }

            let next = CaptureStorage(rootDirectory: root)
            try next.withInterruptedFiles(includeLegacy: { false }) { files in
                #expect(files.count == 2)
                for file in files {
                    #expect(throws: Error.self) {
                        _ = try PendingCapture(restoring: file, storage: next, screenScale: 2)
                    }
                }
            }
            #expect(FileManager.default.fileExists(atPath: oldGIF.path))
            #expect(FileManager.default.fileExists(atPath: oldMP4.path))
            #expect(FileManager.default.fileExists(atPath: isolatedGIF.path))
            #expect(!FileManager.default.fileExists(atPath: next.directory.path))
        }

        // If the old folder itself is read-only (0o555), the writable isolated copy
        // is removed instead and the surviving old pair remains visible (not hidden).
        do {
            let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let (oldMP4, oldGIF) = try await writeGIFRecordingAndReleaseRun(root: root, end: 1.0)
            let oldFolder = oldGIF.deletingLastPathComponent()
            let oldRun = oldFolder.deletingLastPathComponent()
            try Data("keep".utf8).write(to: oldFolder.appending(path: "notes.txt"))
            let isolatedFolder = oldRun.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: isolatedFolder, withIntermediateDirectories: false)
            let isolatedGIF = isolatedFolder.appending(path: oldGIF.lastPathComponent)
            try FileManager.default.linkItem(at: oldGIF, to: isolatedGIF)
            try FileManager.default.linkItem(at: oldMP4, to: isolatedFolder.appending(path: oldMP4.lastPathComponent))
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: oldFolder.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: oldFolder.path) }

            let next = CaptureStorage(rootDirectory: root)
            try next.withInterruptedFiles(includeLegacy: { false }) { files in
                #expect(files.count == 1)
                #expect(files.first?.standardizedFileURL.path == oldGIF.standardizedFileURL.path)
            }
            #expect(!FileManager.default.fileExists(atPath: isolatedFolder.path))
            #expect(FileManager.default.fileExists(atPath: oldGIF.path))
            #expect(FileManager.default.fileExists(atPath: oldMP4.path))
        }
    }

    @Test func aFailedDiscardOfAPendingGIFMP4KeepsItsFormatMarker() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let mp4: URL
        do {
            let run = CaptureStorage(rootDirectory: root)
            let folder = try run.makeCaptureDirectory()
            mp4 = folder.appending(path: ScreenshotWriter.fileName(capturedAt: Date(), pathExtension: "mp4"))
            try await TestVideos.makeMP4(at: mp4, frames: [(.blue, 0)], end: 1.0)
            CaptureStorage.setPendingGIF(true, in: folder)
            withExtendedLifetime(run) {}
        }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: mp4.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: mp4.path) }

        let next = CaptureStorage(rootDirectory: root)
        try next.withInterruptedFiles(includeLegacy: { false }) { files in
            let file = try #require(files.first)
            #expect(throws: Error.self) { try next.discard(file) }
        }

        #expect(FileManager.default.fileExists(atPath: mp4.path))
        #expect(CaptureStorage.isPendingGIF(in: mp4.deletingLastPathComponent()))
    }

    @Test func anInterruptedGIFConversionRestoresAsGIFCleansTempFileAndFinishesEncoding() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let mp4: URL
        let tempGIF: URL
        do {
            let run = CaptureStorage(rootDirectory: root)
            let folder = try run.makeCaptureDirectory()
            mp4 = folder.appending(path: ScreenshotWriter.fileName(capturedAt: Date(), pathExtension: "mp4"))
            try await TestVideos.makeMP4(at: mp4, frames: [(.blue, 0)], end: 1.0)
            CaptureStorage.setPendingGIF(true, in: folder)
            tempGIF = folder.appending(path: "encoding-\(UUID().uuidString).gif")
            try Data("partial".utf8).write(to: tempGIF)
            withExtendedLifetime(run) {}
        }
        let oldFolder = mp4.deletingLastPathComponent()

        let storage = CaptureStorage(rootDirectory: root)
        var restored: PendingCapture?
        try storage.withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(!FileManager.default.fileExists(atPath: tempGIF.path))
            #expect(files.map(\.lastPathComponent) == [mp4.lastPathComponent])
            restored = try PendingCapture(restoring: try #require(files.first), storage: storage, screenScale: 2)
        }

        let capture = try #require(restored)
        #expect(!FileManager.default.fileExists(atPath: oldFolder.path))
        #expect(capture.kind == .recording(duration: 1.0, format: .gif))
        let encodedURL = try await capture.fileURL()
        #expect(encodedURL.pathExtension == "gif")
        #expect(GIFFileInfo(contentsOf: encodedURL) != nil)
        #expect(!CaptureStorage.isPendingGIF(in: encodedURL.deletingLastPathComponent()))
        storage.removeFiles()
    }

    @Test(arguments: [true, false])
    func anInterruptedTrimLeavesNothingOnceItsRecordingIsRestoredOrDiscarded(restores: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let mp4 = try await writeRecordingAndReleaseRun(root: root, end: 1.5)
        let original = try Data(contentsOf: mp4)
        let folder = mp4.deletingLastPathComponent()
        // Stopped before the finished cut took the recording's place.
        try FileManager.default.copyItem(at: mp4, to: folder.appending(path: "trimming-\(UUID().uuidString).mp4"))
        // Stopped while AVFoundation was still writing the cut.
        let unfinished = "trimming-\(UUID().uuidString).mp4"
        try Data().write(to: folder.appending(path: unfinished))
        try Data("partial".utf8).write(to: folder.appending(path: unfinished + ".sb-0b220e3e-St5Ded"))

        let storage = CaptureStorage(rootDirectory: root)
        try storage.withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(files.map(\.lastPathComponent) == [mp4.lastPathComponent])
            let file = try #require(files.first)
            #expect(try Data(contentsOf: file) == original)
            if restores {
                let capture = try PendingCapture(restoring: file, storage: storage, screenScale: 2)
                #expect(try Data(contentsOf: try #require(capture.readyFileURL)) == original)
            } else {
                try storage.discard(file)
            }
        }

        #expect(!FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().path))
        storage.removeFiles()
    }

    @Test func aTrimLeftBehindByAnEarlierDiscardIsRemovedWithItsFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let mp4 = try await writeRecordingAndReleaseRun(root: root, end: 1)
        let folder = mp4.deletingLastPathComponent()
        try FileManager.default.moveItem(at: mp4, to: folder.appending(path: "trimming-\(UUID().uuidString).mp4"))

        try CaptureStorage(rootDirectory: root).withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(files.isEmpty)
        }

        #expect(!FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().path))
    }

    @Test func cleaningUpTrimsKeepsLiveRunsAndFilesThatOnlyLookAlike() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: "PashariTests-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: root) }
        let live = CaptureStorage(rootDirectory: root)
        let liveFolder = try live.makeCaptureDirectory()
        let trimName = "trimming-\(UUID().uuidString).mp4"
        var kept = [liveFolder.appending(path: trimName), liveFolder.appending(path: trimName + ".sb-0b220e3e-St5Ded")]

        let mp4 = try await writeRecordingAndReleaseRun(root: root, end: 1)
        let folder = mp4.deletingLastPathComponent()
        let outside = root.appending(path: "outside.mp4")
        kept += [mp4, outside] + [
            "trimming-notes.mp4", "my-\(trimName)", "\(trimName).txt", "trimming-\(UUID().uuidString).mov",
        ].map { folder.appending(path: $0) }
        for file in kept where file != mp4 {
            try Data("keep".utf8).write(to: file)
        }
        let link = folder.appending(path: "trimming-\(UUID().uuidString).mp4")
        try manager.createSymbolicLink(at: link, withDestinationURL: outside)
        let directory = folder.appending(path: "trimming-\(UUID().uuidString).mp4")
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        let trim = folder.appending(path: trimName)
        try Data("partial".utf8).write(to: trim)

        try CaptureStorage(rootDirectory: root).withInterruptedFiles(includeLegacy: { false }) { files in
            #expect(files.map(\.lastPathComponent) == [mp4.lastPathComponent])
        }

        #expect(!manager.fileExists(atPath: trim.path))
        for file in kept + [link, directory] {
            #expect(manager.fileExists(atPath: file.path), "\(file.lastPathComponent)")
        }
        live.removeFiles()
    }

    private func writeGIFRecordingAndReleaseRun(root: URL, end: Double) async throws -> (mp4: URL, gif: URL) {
        let run = CaptureStorage(rootDirectory: root)
        let folder = try run.makeCaptureDirectory()
        let mp4 = folder.appending(path: ScreenshotWriter.fileName(capturedAt: Date(), pathExtension: "mp4"))
        try await TestVideos.makeMP4(at: mp4, frames: [(.blue, 0)], end: end)
        let gif = RecordingFiles.gifURL(for: mp4)
        try await RecordingFiles.exportGIF(mp4, to: gif)
        return withExtendedLifetime(run) { (mp4, gif) }
    }

    private func writeRecordingAndReleaseRun(root: URL, end: Double) async throws -> URL {
        let run = CaptureStorage(rootDirectory: root)
        let url = try run.makeCaptureDirectory()
            .appending(path: ScreenshotWriter.fileName(capturedAt: Date(), pathExtension: "mp4"))
        try await TestVideos.makeMP4(at: url, frames: [(.blue, 0)], end: end)
        return withExtendedLifetime(run) { url }
    }
}

@MainActor
struct RecordingQuitTests {
    @Test func quittingAsksFirstWhileAPlayerIsOpen() async throws {
        let sample = try await SampleRecording()
        defer { sample.remove() }
        let delegate = AppDelegate(thumbnailController: ThumbnailController(storage: sample.storage))
        var questions = 0
        delegate.confirmQuit = {
            questions += 1
            return false
        }
        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateNow)

        let player = RecordingPlayerWindowController(recording: sample.recording, storage: sample.storage)
        delegate.playerController.keep(player)

        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateCancel)
        #expect(questions == 1)
        player.window.close()
        for _ in 0..<100 where delegate.playerController.hasOpenPlayers {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!delegate.playerController.hasOpenPlayers)
    }
}

/// Quitting while recording, which needs the screen.
@MainActor
@Suite(
    .serialized,
    .enabled(if: CGPreflightScreenCaptureAccess(), "needs the Screen Recording permission"),
    .takesTurnsOnTheScreen
)
struct QuitWhileRecordingTests {
    @Test func aRecordingThatIsRunningEndsAndJoinsTheThumbnailsBeforeTheQuestion() async throws {
        let page = try await ColorPage.show(.pageBlue)
        defer { page.close() }
        _ = try await page.listedContent()
        let storage = try TestStorage()
        defer { storage.remove() }
        let thumbnails = ThumbnailController(storage: storage.storage)
        defer {
            while let card = thumbnails.cards.first { card.onClose?() }
        }
        let displayID = try #require(page.window.screen?.displayID)
        let delegate = AppDelegate(thumbnailController: thumbnails) { thumbnails in
            CaptureCoordinator(
                thumbnailController: thumbnails,
                ensurePermission: { true },
                makeRecordingSession: { storage in
                    AreaRecordingSession(
                        storage: storage,
                        remembered: (displayID, page.area),
                        rememberArea: { _ in },
                        readFormat: { .mp4 },
                        readAudio: { .none }
                    )
                }
            )
        }
        var questions = 0
        delegate.confirmQuit = {
            questions += 1
            return false
        }
        var replies: [Bool] = []
        delegate.replyToQuit = { replies.append($0) }

        delegate.captureCoordinator.recordArea()
        try await waitUntil { NSApp.windows.contains { ($0 as? OverlayPanel)?.contentView is RecordingAreaView && $0.isVisible } }
        delegate.captureCoordinator.recordArea()
        try await waitUntil { delegate.captureCoordinator.isRecording }
        try await Task.sleep(for: .milliseconds(300))

        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateLater)
        try await waitUntil { !replies.isEmpty }

        #expect(replies == [false])
        #expect(questions == 1)
        #expect(!delegate.captureCoordinator.isRecording)
        #expect(thumbnails.pendingCount == 1)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<150 where !condition() {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(condition())
    }
}
