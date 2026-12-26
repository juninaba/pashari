import Foundation
import Vision

enum QRCodeReader {
    /// Longer hosts could be cut off in the message that offers to open the
    /// link, which would hide the end that says whose site it is.
    private nonisolated static let maximumHostLength = 80

    /// The contents of each different code, in reading order. Codes that are
    /// empty or do not hold text are left out.
    @concurrent
    static func read(_ image: CGImage) async throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image).perform([request])

        let codes = (request.results ?? []).compactMap { code -> TextRecognizer.Fragment? in
            guard let contents = code.payloadStringValue, !contents.isEmpty else { return nil }
            return TextRecognizer.Fragment(contents, code.boundingBox)
        }
        var seen: Set<String> = []
        return TextRecognizer.rows(in: codes).joined().map(\.text).filter { seen.insert($0).inserted }
    }

    /// The web page to offer to open, if `contents` is one web address.
    /// Anything else is only copied: a code can also hold a file path or an
    /// address that makes another app act. An address with a user name is
    /// left out too, since `https://apple.com@example.com` opens example.com.
    nonisolated static func link(in contents: [String]) -> URL? {
        guard
            contents.count == 1,
            let url = URL(string: contents[0].trimmingCharacters(in: .whitespacesAndNewlines)),
            let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = url.host(), !host.isEmpty, host.count <= maximumHostLength,
            url.user() == nil, url.password() == nil
        else { return nil }
        return url
    }
}
