import CoreGraphics
import Foundation

nonisolated struct PersonalInfoDetector {
    private let contacts: NSDataDetector
    private let addresses: NSDataDetector
    private let patterns: PersonalInfoPatterns

    init() throws {
        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber]
        contacts = try NSDataDetector(types: types.rawValue)
        addresses = try NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue)
        patterns = try PersonalInfoPatterns()
    }

    // Unlike phone numbers, an address can continue across a separator.
    // Use spaces so the offsets still refer to the original text.
    private func streetRanges(in text: String) -> [NSRange] {
        let input = text.replacing(#/[／、｜]|\n(?=\p{L})/#, with: " ")
        return addresses.matches(in: input, range: NSRange(text.startIndex..., in: text)).map { match in
            // The detector can take just the digits from the next field,
            // e.g. the 24 in "、24時間受付", as another house number.
            if let range = Range(match.range, in: text), range.upperBound < text.endIndex,
               text[range.upperBound].isLetter,
               let digits = text[range].firstMatch(of: #/\s*[／、｜]\s*\d+$/#) {
                return NSRange(range.lowerBound..<digits.range.lowerBound, in: text)
            }
            return match.range
        }
    }

    /// `names` are the people's names that a separate search found in the text.
    func ranges(in lines: [(text: String, frame: CGRect)], names: [String] = []) throws -> [[Range<String.Index>]] {
        let frames = lines.map(\.frame)
        let neighbours = lines.indices.map { self.neighbours(of: $0, in: frames) }
        // The digits in CVV2 or 暗証番号※（4桁） are part of the label.
        let hasDigits = lines.map {
            PersonalInfoPatterns.folded($0.text).replacing(#/(?:(?i:cv[cv]2)|\p{L})(?: ?[*※])?(?: ?\([^)]*\))?/#, with: "")
                .contains(where: \.isNumber)
        }
        func label(at index: Int?) -> String? {
            guard let index, lines[index].text.utf16.count <= 30 else { return nil }
            return lines[index].text
        }
        var results: [[Range<String.Index>]] = []
        for (i, line) in lines.enumerated() {
            try Task.checkCancellation()
            // In a column, the label is the last line above that has no digits.
            var header = neighbours[i].above
            while let line = header, hasDigits[line] { header = neighbours[line].above }
            results.append(ranges(in: line.text, after: label(at: neighbours[i].left), below: label(at: header)))
        }
        // A city and postcode may only be recognized with the street above
        // them. Keep nearby, left-aligned lines together, even in a table.
        var blocks: [[Int]] = []
        for (i, line) in lines.enumerated() {
            let column = blocks.lastIndex { block in
                let above = lines[block.last!].frame
                let height = max(above.height, line.frame.height)
                return abs(above.minX - line.frame.minX) <= height
                    && line.frame.midY > above.maxY && line.frame.minY - above.maxY <= height
            }
            if let column {
                blocks[column].append(i)
            } else {
                blocks.append([i])
            }
        }
        // Only supplement the per-line results with addresses that span
        // a newline. Each line gets its own selectable box.
        for block in blocks where block.count > 1 {
            try Task.checkCancellation()
            let text = block.map { lines[$0].text }.joined(separator: "\n")
            let streets = postalAddresses(in: text).map { NSRange($0, in: text) }
            var offset = 0
            for i in block {
                let line = lines[i].text
                let span = NSRange(location: offset, length: line.utf16.count)
                for street in streets {
                    let part = NSIntersectionRange(street, span)
                    guard part.length > 0, part != street,
                          let range = Range(NSRange(location: part.location - offset, length: part.length), in: line)
                    else { continue }
                    // An isolated line can stop at the municipality and miss the town.
                    if let index = results[i].firstIndex(where: { $0.overlaps(range) }) {
                        if range.contains(results[i][index]) { results[i][index] = range }
                    } else {
                        results[i].append(range)
                    }
                }
                offset = NSMaxRange(span) + 1
            }
        }
        for (i, matches) in try PersonNameFinder.ranges(of: names, in: lines.map(\.text)).enumerated() {
            // A name can be part of an email or postal address.
            results[i] += matches.filter { name in !results[i].contains { $0.contains(name) } }
        }
        return results
    }

    private func neighbours(of index: Int, in frames: [CGRect]) -> (left: Int?, above: Int?) {
        let frame = frames[index]
        let left = frames.indices.filter { i in
            let other = frames[i]
            return other.maxX <= frame.minX
                && min(other.maxY, frame.maxY) - max(other.minY, frame.minY) > min(other.height, frame.height) / 2
        }.max { frames[$0].maxX < frames[$1].maxX }
        let above = frames.indices.filter { i in
            let other = frames[i]
            let height = max(other.height, frame.height)
            return (abs(other.minX - frame.minX) <= height || abs(other.maxX - frame.maxX) <= height)
                && frame.midY > other.maxY && frame.minY - other.maxY <= height * 2
        }.max { frames[$0].maxY < frames[$1].maxY }
        return (left, above)
    }

    func ranges(in text: String, after left: String? = nil, below header: String? = nil) -> [Range<String.Index>] {
        // These substitutions preserve the UTF-16 offsets used by NSDataDetector.
        let input = text.replacingOccurrences(of: "＠", with: "@").replacingOccurrences(of: "’", with: "'")
        // Leave intact addresses and URLs to the detector. OCR sometimes
        // splits an email at @ or a dot, losing the start of the address.
        // After a complete domain, ". or" can start a new sentence.
        // Only repair a trailing space in known compound suffixes.
        let spacedEmail = #/
            [a-zA-Z0-9!\#$%&'*+=?^_`{|}~’-]+ (?:\s*\.\s*[a-zA-Z0-9!\#$%&'*+=?^_`{|}~’-]+)*
            \s*[@＠]\s* [a-zA-Z0-9-]+ \s*\.\s*
            (?:[a-zA-Z0-9-]+(?:\.|\s+\.\s*))*
            (?:(?i:co\.\s+(?:uk|jp)|com\.\s+au)\b | [a-zA-Z0-9-]+)
            /#
        let emails = input.contains("@") ? text.ranges(of: spacedEmail).filter {
            text[$0].contains(where: \.isWhitespace)
        } : []

        // Split off postal addresses before detection. Otherwise a trailing
        // "TEL 090" can be interpreted as part of the street address.
        let addresses = postalAddresses(in: text)

        // A comma can separate a URL and a phone number or belong to a query.
        let separators = "／、｜・•;|"
        let segments: [Substring] = text.split { separators.contains($0) }
        var links: [Range<String.Index>] = []
        for segment in segments where segment.contains("/") || segment.contains("?") {
            var start = segment.startIndex
            while start < segment.endIndex {
                let span = NSRange(start..<segment.endIndex, in: text)
                let link = contacts.matches(in: input, range: span).first {
                    $0.url?.scheme == "http" || $0.url?.scheme == "https"
                }
                guard let link, let range = Range(link.range, in: text) else { break }
                if let comma = text[range].firstIndex(of: ","), !text[range.lowerBound..<comma].contains("?") {
                    links.append(range.lowerBound..<comma)
                    // The next field may itself be a URL.
                    start = text.index(after: comma)
                } else {
                    links.append(range)
                    start = range.upperBound
                }
            }
        }

        func detect(_ range: Range<String.Index>) -> [Range<String.Index>] {
            // A space can join the next field's digits to a phone number.
            // Keep the original offsets but detect each field separately.
            let fields: [Substring] = text[range].split { $0 == "/" || $0 == "," || separators.contains($0) }
            let matches = fields.flatMap { field in
                let span = NSRange(field.startIndex..<field.endIndex, in: text)
                return contacts.matches(in: input, range: span)
            }
            return matches.compactMap { match in
                guard let range = Range(match.range, in: text) else { return nil }
                if match.resultType == .link {
                    switch match.url?.scheme {
                    case "mailto": return range
                    case "tel": return text[range].dropFirst(4).startIndex..<range.upperBound
                    default: return nil
                    }
                }
                guard patterns.isPhoneNumber(range, in: text, after: left, below: header) else { return nil }
                // Vision can read a vertical separator as 1 and attach
                // the following digits to a Japanese mobile number.
                if match.resultType == .phoneNumber,
                   let mobile = text[range].prefixMatch(of: #/0[789]0-\d{4}-\d{4}(?=1\d)/#) {
                    return mobile.range
                }
                return range
            }
        }

        var ranges: [Range<String.Index>] = []
        var start = text.startIndex
        let fields = (addresses + emails + links).sorted { $0.lowerBound < $1.lowerBound }
        for field in fields where field.lowerBound >= start {
            ranges += detect(start..<field.lowerBound)
            if !links.contains(field) { ranges.append(field) }
            start = field.upperBound
        }
        ranges += detect(start..<text.endIndex)

        // Hide the whole link if it grants access. Other links can only hold
        // an IP address, since their paths are full of card and key shapes.
        // A ; or a full-width ？, ＝ or ％ from OCR ends a link too early.
        var wholeLinks = links
        if text.contains(where: { ";？＝＆％".contains($0) }) {
            let input = PersonalInfoPatterns.folded(text)
            wholeLinks += contacts.matches(in: input, range: NSRange(text.startIndex..., in: text))
                .filter { $0.url?.scheme == "http" || $0.url?.scheme == "https" }
                .compactMap { Range($0.range, in: text) }
        }
        // A password can end with symbols that the detector leaves out.
        var secrets = wholeLinks.filter { patterns.grantsAccess(text[$0]) }.map { link in
            let symbols = PersonalInfoPatterns.folded(String(text[link.upperBound...])).prefix {
                $0.isASCII && !$0.isLetter && !$0.isNumber && !$0.isWhitespace
            }
            return link.lowerBound..<text.index(link.upperBound, offsetBy: symbols.count)
        }
        let labels = ["", left, header].compactMap { $0 }
        secrets += labels.flatMap { patterns.ranges(in: text, after: $0) }.filter { secret in
            !links.contains { link in
                // A key can take the punctuation after the link along.
                link.contains(secret.lowerBound) && secret.lowerBound != link.lowerBound
                    && text[min(link.upperBound, secret.upperBound)..<secret.upperBound].allSatisfy(\.isPunctuation)
                    && !["://", "://["].contains { text[link.lowerBound..<secret.lowerBound].hasSuffix($0) }
            }
        }
        // Merge overlapping matches, so that a pattern can add to what the
        // detectors found above but never uncover a part of it.
        for secret in secrets {
            let overlapping = ranges.filter { $0.overlaps(secret) }
            ranges.removeAll(where: overlapping.contains)
            ranges.append(overlapping.reduce(secret) {
                min($0.lowerBound, $1.lowerBound)..<max($0.upperBound, $1.upperBound)
            })
        }
        return ranges.sorted { $0.lowerBound < $1.lowerBound }
    }

    private func postalAddresses(in text: String) -> [Range<String.Index>] {
        var streets = streetRanges(in: text).compactMap { Range($0, in: text) }
        // Allow a town on the next line if a street number follows.
        // Otherwise stop at the line break after a postcode and town.
        let address = #/
            (?:
                (?:〒\s*\d{3}[-−ー－]?\d{4}\s*)?
                \p{Han}{2,3}[都道府県]\s*[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}々ー]+[市区町村]
                (?:\s*[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}々ー])*\s*\d[^\s、。,／/｜|：:（(・]*
              | 〒\s*\d{3}[-−ー－]?\d{4}\s*\p{Han}{2,3}[都道府県]
                (?:\h*[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}々ー])*
            )
            (?:[\s、（(・]+[^\s、。,／/｜|：:]*
                (?:(?:\s+\d+)?\s*号室[）)]? | (?:ビル|マンション)\h*\d+\b)
            )?
            | 〒\s*\d{3}[-−ー－]?\d{4}
            /#
        for range in text.ranges(of: address) {
            if let i = streets.firstIndex(where: { $0.overlaps(range) }) {
                streets[i] = min(range.lowerBound, streets[i].lowerBound)..<max(range.upperBound, streets[i].upperBound)
            } else {
                streets.append(range)
            }
        }
        guard !streets.isEmpty else { return [] }
        // メール also occurs in building names such as グランメール205号室.
        // Look beyond the address for a separator or an actual email.
        let labels = text.ranges(of: #/
            \s*(?:電話|連絡先
                |(?:営業|受付)時間(?=\s*[:：\d])
                |\s+(?=\d{1,2}時|0\d{1,3}-\d{1,4}-\d{3,4})
                |メール(?:アドレス)?(?=\s*(?:[：:]|[a-zA-Z0-9.!\#$%&'*+/=?^_`’{|}~-]+\s*[@＠]))
                |(?i:TEL|FAX)(?=[\s:：]|\d{2,4}-)
                |[（(・](?!\s*\d+\s*号室)(?=\s*\d))
            /#)
        return streets.map { range in
            let label = labels.first { $0.lowerBound > range.lowerBound && $0.lowerBound < range.upperBound }
            return range.lowerBound..<(label?.lowerBound ?? range.upperBound)
        }
    }
}
