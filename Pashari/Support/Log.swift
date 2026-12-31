import Foundation
import os

enum Log {
    nonisolated private static let subsystem = Bundle.main.bundleIdentifier ?? "Pashari"

    nonisolated static let app = Logger(subsystem: subsystem, category: "app")
    nonisolated static let capture = Logger(subsystem: subsystem, category: "capture")
    nonisolated static let guide = Logger(subsystem: subsystem, category: "guide")
    nonisolated static let selection = Logger(subsystem: subsystem, category: "selection")
    nonisolated static let thumbnail = Logger(subsystem: subsystem, category: "thumbnail")
}

extension Error {
    nonisolated var logCode: String {
        let error = self as NSError
        return "\(error.domain) \(error.code)"
    }
}
