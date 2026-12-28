import AppKit

enum Clipboard {
    /// `pasteboard` is a parameter so tests can use a private pasteboard
    /// instead of the user's real clipboard.
    static func copy(text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    static func copy(pngData: Data, to pasteboard: NSPasteboard = .general) throws {
        pasteboard.clearContents()
        guard pasteboard.setData(pngData, forType: .png) else {
            throw CaptureError.cannotWriteClipboard
        }
    }

    /// The file itself, as Finder copies it: apps such as Slack, Messages
    /// and browsers take it from there when it is pasted.
    @discardableResult
    static func copy(fileURL url: URL, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL])
    }
}

/// A copy that needs time before it can write. Made when the user asks for
/// it, and checked right before writing: what was copied meanwhile, in
/// Pashari or in another app, is what the user expects to paste.
struct ClipboardRequest {
    /// The newest request for each pasteboard. Thumbnails, pins, editors and
    /// players all count here, so a slow copy in one never replaces a later
    /// one in another. (Tests have pasteboards of their own.)
    private static var latestIDs: [NSPasteboard.Name: UInt64] = [:]

    private let pasteboard: NSPasteboard
    private let id: UInt64
    private let initialChangeCount: Int

    init(for pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
        id = Self.latestIDs[pasteboard.name, default: 0] &+ 1
        initialChangeCount = pasteboard.changeCount
        Self.latestIDs[pasteboard.name] = id
    }

    var isCurrent: Bool {
        id == Self.latestIDs[pasteboard.name] && pasteboard.changeCount == initialChangeCount
    }

    func checkIsCurrent() throws {
        guard isCurrent else { throw CancellationError() }
    }
}
