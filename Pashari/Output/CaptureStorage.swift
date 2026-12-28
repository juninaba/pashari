import Darwin
import Foundation

final class CaptureStorage {
    static let current = CaptureStorage()

    private static let runPrefix = "run-"
    private static let gifFormatMarkerName = ".gif-format"
    private let rootDirectory: URL
    let directory: URL
    private var runLock: RunLock?
    private var interruptedDropRuns: [URL] = []

    init(
        rootDirectory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Pashari/PendingCaptures")
    ) {
        self.rootDirectory = rootDirectory
        directory = rootDirectory.appending(path: Self.runPrefix + UUID().uuidString)
    }

    func makeCaptureDirectory() throws -> URL {
        try ensureRunDirectory()
        let capture = directory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: false)
        return capture
    }

    private func ensureRunDirectory() throws {
        guard runLock == nil else { return }
        let manager = FileManager.default
        try manager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        try excludeRootFromBackup()
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        runLock = try RunLock(directory, wait: true)
    }

    func withInterruptedFiles(
        includeLegacy: () -> Bool,
        _ handle: ([URL]) throws -> Void
    ) throws {
        interruptedDropRuns = []
        guard FileManager.default.fileExists(atPath: rootDirectory.path) else { return }
        try excludeRootFromBackup()
        let directories = try directories(in: rootDirectory)
        let recoverLegacy = includeLegacy()
        var locks: [RunLock] = []
        var files: [URL] = []
        for run in directories {
            let currentFormat = isCurrentFormat(run)
            guard currentFormat || (recoverLegacy && UUID(uuidString: run.lastPathComponent) != nil),
                  let lock = try? RunLock(run, wait: false) else { continue }
            let contents = withExtendedLifetime(lock) { try? scanFiles(in: run) }
            guard let captures = contents else { continue }
            if currentFormat && captures.hasDrop {
                interruptedDropRuns.append(run)
            }
            guard !captures.pending.isEmpty else { continue }
            locks.append(lock)
            files.append(contentsOf: captures.pending)
        }
        try withExtendedLifetime(locks) { try handle(files) }
    }

    static func gifFormatMarker(in capture: URL) -> URL {
        capture.appending(path: gifFormatMarkerName)
    }

    static func setPendingGIF(_ isGIF: Bool, in capture: URL) {
        let marker = gifFormatMarker(in: capture)
        if isGIF {
            FileManager.default.createFile(atPath: marker.path, contents: Data())
        } else {
            try? FileManager.default.removeItem(at: marker)
        }
    }

    static func isPendingGIF(in capture: URL) -> Bool {
        let marker = gifFormatMarker(in: capture)
        return (try? marker.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    func restore(_ file: URL) throws -> URL {
        let manager = FileManager.default
        let capture = file.deletingLastPathComponent()
        try clearAmbiguousDropMarker(in: capture)
        // Refuse to move a file across runs if a failed deduplication left a
        // hard-linked twin in the interrupted run, so hard links never span locks.
        guard linkCount(of: file) == 1 else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let formatMarker = Self.gifFormatMarker(in: capture)

        if file.pathExtension == "gif" {
            let oldRun = capture.deletingLastPathComponent()
            removeInterruptedTempFiles(in: capture)
            let siblingMP4 = file.deletingPathExtension().appendingPathExtension("mp4")
            let hasValidSiblingMP4 = isRegularFile(siblingMP4) && RecordingFileInfo(contentsOf: siblingMP4) != nil
            if hasValidSiblingMP4 {
                guard linkCount(of: siblingMP4) == 1 else {
                    throw CocoaError(.fileWriteNoPermission)
                }
            }
            if isRegularFile(siblingMP4), !hasValidSiblingMP4 {
                try? manager.removeItem(at: siblingMP4)
            }
            if isRegularFile(formatMarker) {
                try? manager.removeItem(at: formatMarker)
            }
            if hasValidSiblingMP4,
               let entries = try? manager.contentsOfDirectory(atPath: capture.path),
               Set(entries.filter { $0 != ".DS_Store" }) == [file.lastPathComponent, siblingMP4.lastPathComponent] {
                try ensureRunDirectory()
                let targetDirectory = directory.appending(path: UUID().uuidString)
                try manager.moveItem(at: capture, to: targetDirectory)
                _ = rmdir(oldRun.path)
                return targetDirectory.appending(path: file.lastPathComponent)
            }
            if hasValidSiblingMP4 {
                guard access(capture.path, W_OK) == 0, access(oldRun.path, W_OK) == 0 else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                let staging = oldRun.appending(path: "restoring-\(UUID().uuidString)")
                let isolated = oldRun.appending(path: UUID().uuidString)
                try manager.createDirectory(at: staging, withIntermediateDirectories: false)
                do {
                    try manager.linkItem(at: file, to: staging.appending(path: file.lastPathComponent))
                    try manager.linkItem(at: siblingMP4, to: staging.appending(path: siblingMP4.lastPathComponent))
                    try manager.moveItem(at: staging, to: isolated)
                } catch {
                    try? manager.removeItem(at: staging)
                    throw error
                }
                do {
                    try manager.removeItem(at: siblingMP4)
                } catch {
                    try? manager.removeItem(at: isolated)
                    throw error
                }
                do {
                    try manager.removeItem(at: file)
                } catch {
                    let isolatedMP4 = isolated.appending(path: siblingMP4.lastPathComponent)
                    if (try? manager.linkItem(at: isolatedMP4, to: siblingMP4)) != nil {
                        try? manager.removeItem(at: isolated)
                    } else {
                        Log.thumbnail.error("Could not restore sibling MP4 after failed GIF unlink; keeping isolated copy in interrupted run")
                    }
                    throw error
                }
                try ensureRunDirectory()
                let targetDirectory = directory.appending(path: UUID().uuidString)
                try manager.moveItem(at: isolated, to: targetDirectory)
                removeEmptyCaptureDirectory(capture)
                return targetDirectory.appending(path: file.lastPathComponent)
            }
            let targetDirectory = try makeCaptureDirectory()
            let destination = targetDirectory.appending(path: file.lastPathComponent)
            do {
                try manager.moveItem(at: file, to: destination)
            } catch {
                _ = rmdir(targetDirectory.path)
                throw error
            }
            removeEmptyCaptureDirectory(capture)
            return destination
        }

        let targetDirectory = try makeCaptureDirectory()
        let destination = targetDirectory.appending(path: file.lastPathComponent)
        let pendingGIF = file.pathExtension == "mp4" && isRegularFile(formatMarker)
        if pendingGIF {
            Self.setPendingGIF(true, in: targetDirectory)
        }
        do {
            try manager.moveItem(at: file, to: destination)
        } catch {
            if pendingGIF {
                Self.setPendingGIF(false, in: targetDirectory)
            }
            _ = rmdir(targetDirectory.path)
            throw error
        }
        if pendingGIF {
            try? manager.removeItem(at: formatMarker)
        }
        removeEmptyCaptureDirectory(capture)
        return destination
    }

    func discard(_ file: URL) throws {
        let capture = file.deletingLastPathComponent()
        try clearAmbiguousDropMarker(in: capture)
        // Deleting the GIF first could leave its source MP4 recoverable after a crash.
        try removeSiblingMP4(of: file)
        try FileManager.default.removeItem(at: file)
        removeGIFFormatMarker(in: capture)
        removeEmptyCaptureDirectory(capture)
    }

    func recordDelivery(of file: URL) {
        let marker = dropMarker(in: file.deletingLastPathComponent())
        if !FileManager.default.createFile(atPath: marker.path, contents: Data(file.lastPathComponent.utf8)) {
            Log.thumbnail.error("Could not mark a working file as delivered")
        }
    }

    func removeFiles() {
        let root = URL(fileURLWithPath: rootDirectory.path)
        guard (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return }
        if runLock != nil {
            try? FileManager.default.removeItem(at: directory)
            runLock = nil
        }
        removeInterruptedDrops()
    }

    private func removeInterruptedDrops() {
        let manager = FileManager.default
        for run in interruptedDropRuns {
            guard let lock = try? RunLock(run, wait: false),
                  let captures = try? captureDirectories(in: run) else { continue }
            withExtendedLifetime(lock) {
                for capture in captures {
                    let marker = dropMarker(in: capture)
                    do {
                        guard let file = droppedFile(in: try captureFiles(in: capture), markedBy: marker) else { continue }
                        try removeSiblingMP4(of: file)
                        try manager.removeItem(at: file)
                        removeGIFFormatMarker(in: capture)
                        try manager.removeItem(at: marker)
                        removeEmptyCaptureDirectory(capture)
                    } catch {
                        Log.thumbnail.error("Could not clean up a completed drop")
                    }
                }
            }
        }
    }

    private func isCurrentFormat(_ directory: URL) -> Bool {
        let name = directory.lastPathComponent
        return name.hasPrefix(Self.runPrefix)
            && UUID(uuidString: String(name.dropFirst(Self.runPrefix.count))) != nil
    }

    private func excludeRootFromBackup() throws {
        var root = rootDirectory
        guard try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
    }

    private func directories(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ).filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private func captureDirectories(in run: URL) throws -> [URL] {
        try directories(in: run).filter { UUID(uuidString: $0.lastPathComponent) != nil }
    }

    private func dropMarker(in capture: URL) -> URL {
        capture.appending(path: ".dropped")
    }

    private func clearAmbiguousDropMarker(in capture: URL) throws {
        let marker = dropMarker(in: capture)
        let properties = try? marker.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        if properties?.isRegularFile == true && properties?.fileSize == 0 {
            try FileManager.default.removeItem(at: marker)
        }
    }

    private func droppedFile(in files: [URL], markedBy marker: URL) -> URL? {
        guard (try? marker.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let name = try? String(contentsOf: marker, encoding: .utf8) else { return nil }
        if name.isEmpty && files.count == 1 { return files.first }
        return files.first { $0.lastPathComponent == name }
    }

    private func scanFiles(in run: URL) throws -> (pending: [URL], hasDrop: Bool) {
        removeInterruptedRestoreStagingDirectories(in: run)
        var pending: [URL] = []
        var hasDrop = false
        for capture in try captureDirectories(in: run) {
            removeInterruptedTempFiles(in: capture)
            guard var files = try? captureFiles(in: capture) else { continue }
            let validGIFBaseNames = Set(
                files
                    .filter { $0.pathExtension == "gif" && GIFFileInfo.isValidGIF(at: $0) }
                    .map { $0.deletingPathExtension().lastPathComponent }
            )
            if files.contains(where: {
                $0.pathExtension == "mp4"
                    && !validGIFBaseNames.contains($0.deletingPathExtension().lastPathComponent)
                    && RecordingFileInfo(contentsOf: $0) == nil
            }) {
                try? FileManager.default.removeItem(at: capture)
                Log.thumbnail.info("Removed a recording that was cut short")
                continue
            }
            let validMP4BaseNames = Set(
                files
                    .filter { $0.pathExtension == "mp4" && RecordingFileInfo(contentsOf: $0) != nil }
                    .map { $0.deletingPathExtension().lastPathComponent }
            )
            files.removeAll { file in
                guard file.pathExtension == "gif",
                      !validGIFBaseNames.contains(file.deletingPathExtension().lastPathComponent),
                      validMP4BaseNames.contains(file.deletingPathExtension().lastPathComponent)
                else { return false }
                try? FileManager.default.removeItem(at: file)
                return true
            }
            files.removeAll { file in
                file.pathExtension == "mp4"
                    && validGIFBaseNames.contains(file.deletingPathExtension().lastPathComponent)
            }
            let dropped = droppedFile(in: files, markedBy: dropMarker(in: capture))
            hasDrop = hasDrop || dropped != nil
            pending.append(contentsOf: files.filter { $0 != dropped })
        }
        return (deduplicateInterruptedHardLinks(in: pending), hasDrop)
    }

    private func captureFiles(in capture: URL) throws -> [URL] {
        let files = try FileManager.default.contentsOfDirectory(
            at: capture, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        )
        return files.filter { file in
            file.lastPathComponent.wholeMatch(of: /pashari-[0-9]{8}-[a-z]{4}((-cutout)?\.png|\.mp4|\.gif)/) != nil
                && isRegularFile(file)
        }
    }

    private func isRegularFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    private struct FileIdentity: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    private func fileIdentity(of url: URL) -> FileIdentity? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return FileIdentity(device: info.st_dev, inode: info.st_ino)
    }

    private func linkCount(of url: URL) -> Int? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return Int(info.st_nlink)
    }

    private func deduplicateInterruptedHardLinks(in files: [URL]) -> [URL] {
        guard files.count > 1 else { return files }
        struct Candidate {
            let index: Int
            let file: URL
            let primaryID: FileIdentity?
            let siblingID: FileIdentity?
            let isCleanPairFolder: Bool
        }
        let manager = FileManager.default
        let candidates: [Candidate] = files.enumerated().map { index, file in
            let primaryID = fileIdentity(of: file)
            if file.pathExtension == "gif" {
                let sibling = file.deletingPathExtension().appendingPathExtension("mp4")
                if isRegularFile(sibling), let siblingID = fileIdentity(of: sibling) {
                    let entries = (try? manager.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)) ?? []
                    let isClean = Set(entries.filter { $0 != ".DS_Store" }) == [
                        file.lastPathComponent, sibling.lastPathComponent,
                    ]
                    return Candidate(
                        index: index,
                        file: file,
                        primaryID: primaryID,
                        siblingID: siblingID,
                        isCleanPairFolder: isClean
                    )
                }
            }
            return Candidate(
                index: index,
                file: file,
                primaryID: primaryID,
                siblingID: nil,
                isCleanPairFolder: false
            )
        }

        func siblingURL(of candidate: Candidate) -> URL? {
            guard candidate.file.pathExtension == "gif" else { return nil }
            let sibling = candidate.file.deletingPathExtension().appendingPathExtension("mp4")
            return isRegularFile(sibling) ? sibling : nil
        }

        func removeDuplicate(_ candidate: Candidate, siblingBackup: URL?) -> Bool {
            let capture = candidate.file.deletingLastPathComponent()
            let sibling = siblingURL(of: candidate)
            do {
                if let sibling {
                    try manager.removeItem(at: sibling)
                }
            } catch {
                return false
            }
            do {
                try manager.removeItem(at: candidate.file)
            } catch {
                if let sibling, let siblingBackup {
                    try? manager.linkItem(at: siblingBackup, to: sibling)
                }
                return false
            }
            removeGIFFormatMarker(in: capture)
            removeEmptyCaptureDirectory(capture)
            return true
        }

        let ordered = candidates.sorted { lhs, rhs in
            if (lhs.siblingID != nil) != (rhs.siblingID != nil) {
                return lhs.siblingID != nil
            }
            if lhs.isCleanPairFolder != rhs.isCleanPairFolder {
                return lhs.isCleanPairFolder
            }
            return lhs.index < rhs.index
        }

        var claimedBy: [FileIdentity: Candidate] = [:]
        var removedIndices: Set<Int> = []
        for candidate in ordered {
            let ids = [candidate.primaryID, candidate.siblingID].compactMap { $0 }
            if let existing = ids.compactMap({ claimedBy[$0] }).first {
                if removeDuplicate(candidate, siblingBackup: siblingURL(of: existing)) {
                    removedIndices.insert(candidate.index)
                } else if (candidate.siblingID != nil && siblingURL(of: candidate) != nil) || existing.siblingID == nil,
                          removeDuplicate(existing, siblingBackup: siblingURL(of: candidate)) {
                    removedIndices.insert(existing.index)
                    let existingIDs = [existing.primaryID, existing.siblingID].compactMap { $0 }
                    for id in existingIDs {
                        claimedBy.removeValue(forKey: id)
                    }
                    for id in ids {
                        claimedBy[id] = candidate
                    }
                }
            } else {
                for id in ids {
                    claimedBy[id] = candidate
                }
            }
        }
        return files.enumerated().compactMap { removedIndices.contains($0.offset) ? nil : $0.element }
    }

    private func removeSiblingMP4(of file: URL) throws {
        guard file.pathExtension == "gif" else { return }
        let siblingMP4 = file.deletingPathExtension().appendingPathExtension("mp4")
        if isRegularFile(siblingMP4) {
            try FileManager.default.removeItem(at: siblingMP4)
        }
    }

    private func removeGIFFormatMarker(in capture: URL) {
        let formatMarker = Self.gifFormatMarker(in: capture)
        if isRegularFile(formatMarker) {
            try? FileManager.default.removeItem(at: formatMarker)
        }
    }

    private func removeInterruptedRestoreStagingDirectories(in run: URL) {
        guard let entries = try? directories(in: run) else { return }
        for entry in entries where entry.lastPathComponent.hasPrefix("restoring-") {
            try? FileManager.default.removeItem(at: entry)
        }
    }

    /// Cleans up what a GIF conversion or a trim that was cut short left
    /// beside the recording. Only call this while holding the run's lock.
    private func removeInterruptedTempFiles(in capture: URL) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: capture, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ) else { return }
        let tempFiles = entries.filter { file in
            let name = file.lastPathComponent
            return ((name.hasPrefix("encoding-") && file.pathExtension == "gif")
                || RecordingFiles.isTrimTempFile(named: name))
                && isRegularFile(file)
        }
        guard !tempFiles.isEmpty else { return }
        for file in tempFiles {
            do {
                try FileManager.default.removeItem(at: file)
            } catch {
                Log.thumbnail.error("Could not clean up an interrupted conversion or trim")
            }
        }
        // Earlier builds discarded the recording but left its trim behind.
        removeEmptyCaptureDirectory(capture)
    }

    private func removeEmptyCaptureDirectory(_ capture: URL) {
        _ = rmdir(capture.path)
        _ = rmdir(capture.deletingLastPathComponent().path)
    }
}

private final class RunLock {
    private let descriptor: Int32

    init(_ directory: URL, wait: Bool) throws {
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard flock(descriptor, wait ? LOCK_EX : LOCK_EX | LOCK_NB) == 0 else {
            let error = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            close(descriptor)
            throw error
        }
        self.descriptor = descriptor
    }

    deinit {
        close(descriptor)
    }
}
