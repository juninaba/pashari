import Foundation
import os

/// Read them in Console.app (filter by "io.github.juninaba.pashari"), or:
///
///     log stream --level debug --predicate 'subsystem == "io.github.juninaba.pashari"'
enum Log {
    nonisolated private static let subsystem = Bundle.main.bundleIdentifier ?? "Pashari"

    nonisolated static let app = Logger(subsystem: subsystem, category: "app")
    nonisolated static let capture = Logger(subsystem: subsystem, category: "capture")
    nonisolated static let guide = Logger(subsystem: subsystem, category: "guide")
    nonisolated static let selection = Logger(subsystem: subsystem, category: "selection")
    nonisolated static let thumbnail = Logger(subsystem: subsystem, category: "thumbnail")
}

extension Error {
    /// What a log may show publicly: which error it is, but not its
    /// description, which can hold file paths with the user's name in them.
    nonisolated var logCode: String {
        let error = self as NSError
        return "\(error.domain) \(error.code)"
    }
}
