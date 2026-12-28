import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ScreenshotWriter {
    static func save(_ screenshot: Screenshot, in directory: URL) async throws -> URL {
        let data = try await pngData(for: screenshot)
        return try await write(data, in: directory, named: fileName(for: screenshot))
    }

    @concurrent
    static func write(_ data: Data, in directory: URL, named fileName: String) async throws -> URL {
        let url = availableURL(in: directory, named: fileName)
        do {
            try data.write(to: url, options: .withoutOverwriting)
        } catch {
            throw CaptureError.cannotWriteFile(url)
        }
        return url
    }

    static func fileName(for screenshot: Screenshot) -> String {
        let suffix = screenshot.isCutout ? "-cutout.png" : ".png"
        return baseName(capturedAt: screenshot.capturedAt) + suffix
    }

    nonisolated static func fileName(capturedAt date: Date, pathExtension: String = "png") -> String {
        "\(baseName(capturedAt: date)).\(pathExtension)"
    }

    nonisolated static func availableURL(in directory: URL, named fileName: String) -> URL {
        var url = directory.appending(path: fileName)
        let pathExtension = url.pathExtension
        let baseName = url.deletingPathExtension().lastPathComponent
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appending(path: "\(baseName)-\(counter).\(pathExtension)")
            counter += 1
        }
        return url
    }

    private nonisolated static func baseName(capturedAt date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyyMMdd"
        return "pashari-\(formatter.string(from: date))-\(timeCode(for: date, in: calendar))"
    }

    nonisolated static func timeCode(for date: Date, in calendar: Calendar) -> String {
        let seconds = date.timeIntervalSince(calendar.startOfDay(for: date))
        var count = min(max(Int(seconds * 4), 0), 26 * 26 * 26 * 26 - 1)

        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        var code = ""
        for _ in 0..<4 {
            code.insert(letters[count % 26], at: code.startIndex)
            count /= 26
        }
        return code
    }

    @concurrent
    static func pngData(for screenshot: Screenshot) async throws -> Data {
        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                data,
                UTType.png.identifier as CFString,
                1,
                nil
            )
        else {
            throw CaptureError.cannotEncodeImage
        }

        let dpi = 72 * screenshot.scale
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        CGImageDestinationAddImage(destination, screenshot.image, properties as CFDictionary)

        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.cannotEncodeImage
        }
        return data as Data
    }
}
