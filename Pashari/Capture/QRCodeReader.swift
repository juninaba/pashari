import Foundation
import Vision

enum QRCodeReader {
    private nonisolated static let maximumHostLength = 80

    @concurrent
    static func read(_ image: CGImage) async throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image).perform([request])

        let codes = (request.results ?? []).compactMap { code -> TextRecognizer.Fragment? in
            guard let contents = code.payloadStringValue, !contents.isEmpty else { return nil }
            return TextRecognizer.Fragment(contents, code.boundingBox)
        }
        var seen: Set<Data> = []
        return TextRecognizer.rows(in: codes).joined().map(\.text).filter { seen.insert(Data($0.utf8)).inserted }
    }

    nonisolated static func link(in contents: [String]) -> URL? {
        guard contents.count == 1 else { return nil }
        let text = contents[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
            let site = text.range(of: "^https?://[^/?#]+", options: [.regularExpression, .caseInsensitive])
        else { return nil }
        let page = text[site.upperBound...]
            .replacingOccurrences(of: "%(?![0-9A-Fa-f]{2})", with: "%25", options: .regularExpression)
            .unicodeScalars.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            .compactMap { String($0).addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(["%"])) }
            .joined(separator: "#")
        guard
            let url = URL(string: text[site] + page),
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let host = parts.encodedHost, !host.isEmpty, !host.contains("%"), host.count <= maximumHostLength,
            !isReadAsAnotherAddress(host),
            // `user` is also nil when its escapes are not valid UTF-8.
            parts.percentEncodedUser == nil, parts.percentEncodedPassword == nil
        else { return nil }
        return url
    }

    /// Browsers take a host for an IP address if its last part is a number,
    /// also in base 8 or 16 or with fewer parts: 010.0.0.1 opens 8.0.0.1.
    private nonisolated static func isReadAsAnotherAddress(_ host: String) -> Bool {
        let endsInNumber = "(^|\\.)([0-9]+|0[xX][0-9a-fA-F]*)\\.?$"
        let plainAddress = "^((0|[1-9][0-9]*)(\\.|$)){4}$"
        return host.range(of: endsInNumber, options: .regularExpression) != nil
            && host.range(of: plainAddress, options: .regularExpression) == nil
    }
}
