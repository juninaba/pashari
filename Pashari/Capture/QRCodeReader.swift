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
        // Equal strings can differ in their bytes, and so in the page they lead to.
        var seen: Set<Data> = []
        return TextRecognizer.rows(in: codes).joined().map(\.text).filter { seen.insert(Data($0.utf8)).inserted }
    }

    /// The web page to offer to open, if `contents` is one web address.
    /// Anything else is only copied: a code can also hold a file path or an
    /// address that makes another app act. So is an address whose site is
    /// hard to tell: `https://apple.com@example.com` opens example.com, and
    /// a host can hide its real name behind percent escapes.
    nonisolated static func link(in contents: [String]) -> URL? {
        guard contents.count == 1 else { return nil }
        let text = contents[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
            let site = text.range(of: "^https?://[^/?#]+", options: [.regularExpression, .caseInsensitive])
        else { return nil }
        // `URL` would escape the % of existing escapes again once any other
        // character needs escaping, such as a second #. That leads to
        // another page.
        let page = text[site.upperBound...]
            .replacingOccurrences(of: "%(?![0-9A-Fa-f]{2})", with: "%25", options: .regularExpression)
            // As a Character, a # joins a combining mark after it.
            .unicodeScalars.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            .compactMap { String($0).addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(["%"])) }
            .joined(separator: "#")
        guard
            let url = URL(string: text[site] + page),
            // `url.host()` escapes the letters that the message shows as xn--.
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let host = parts.encodedHost, !host.isEmpty, !host.contains("%"), host.count <= maximumHostLength,
            !isReadAsAnotherAddress(host),
            // `user` is also nil when its escapes are not valid UTF-8.
            parts.percentEncodedUser == nil, parts.percentEncodedPassword == nil
        else { return nil }
        return url
    }

    /// Browsers read a number with a leading zero in base 8, so 010.0.0.1
    /// opens 8.0.0.1. They also accept base 16 and fewer than four numbers.
    private nonisolated static func isReadAsAnotherAddress(_ host: String) -> Bool {
        var address = in_addr()
        guard inet_aton(host.hasSuffix(".") ? String(host.dropLast()) : host, &address) != 0 else { return false }
        return withUnsafeBytes(of: address.s_addr) { $0.map(String.init).joined(separator: ".") } != host
    }
}
