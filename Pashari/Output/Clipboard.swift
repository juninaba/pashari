import AppKit

enum Clipboard {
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

    @discardableResult
    static func copy(fileURL url: URL, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL])
    }
}

struct ClipboardRequest {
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
