import CoreGraphics
import Foundation

/// A search runs on the original pixels inside the current crop. Only the
/// proposed rectangles, in editor coordinates, leave the recognition task.
nonisolated enum SmartRedaction {
    case personalInfo
    case sameText(under: CGRect)

    enum SearchError: Error {
        case noSourceText
    }

    @concurrent
    func find(in image: CGImage, visibleRect: CGRect, excluding redactions: [CGRect]) async throws -> [CGRect] {
        try boxes(in: TextRecognizer.fragments(in: image), visibleRect: visibleRect, excluding: redactions) {
            TextRecognizer.characterCenters(for: $0, in: image)
        }
    }

    func boxes(
        in fragments: [TextRecognizer.Fragment],
        visibleRect: CGRect,
        excluding redactions: [CGRect],
        characterCenters: (TextRecognizer.Fragment) -> [CGFloat]? = { _ in nil }
    ) throws -> [CGRect] {
        let groups = TextRecognizer.rows(in: fragments).flatMap { self.groups(in: $0, crop: visibleRect) }
        let lines = try groups.map { group in
            try Task.checkCancellation()
            return SearchText(group, for: self, crop: visibleRect, characterCenters: characterCenters)
        }
        let ranges: (String) -> [Range<String.Index>]
        switch self {
        case .personalInfo:
            ranges = try PersonalInfoDetector().ranges
        case .sameText:
            let terms = Set(lines.compactMap(\.sourceText))
            guard !terms.isEmpty else { throw SearchError.noSourceText }
            ranges = { text in terms.flatMap { text.ranges(of: $0) } }
        }

        var results: [CGRect] = []
        for line in lines {
            try Task.checkCancellation()
            for range in ranges(line.text) {
                guard let bounds = line.bounds(for: range) else { continue }
                let rect = Self.imageRect(bounds, in: visibleRect)
                guard !rect.isEmpty, !redactions.contains(where: { $0.contains(rect) }) else { continue }

                // OCR boxes are approximate. Round the padded edges outwards.
                let padded = rect.insetBy(dx: -max(2, rect.height * 0.25), dy: -max(2, rect.height * 0.15))
                let box = padded.integral.intersection(visibleRect)
                if !results.contains(box) { results.append(box) }
            }
        }
        return results.sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
    }

    /// Compare gaps in line heights, independent of Retina scale or crop size.
    private func groups(in row: [TextRecognizer.Fragment], crop: CGRect) -> [[TextRecognizer.Fragment]] {
        let maxGap: CGFloat = switch self {
        case .personalInfo: 3
        case .sameText: 8 // First and last names can occupy separate fields.
        }
        var groups: [[TextRecognizer.Fragment]] = []
        for fragment in row {
            if let previous = groups.last?.last,
               (fragment.bounds.minX - previous.bounds.maxX) * crop.width
                <= maxGap * min(fragment.bounds.height, previous.bounds.height) * crop.height {
                groups[groups.count - 1].append(fragment)
            } else {
                groups.append([fragment])
            }
        }
        return groups
    }

    /// Vision's normalized origin is at the bottom left of the cropped image.
    static func imageRect(_ bounds: CGRect, in crop: CGRect) -> CGRect {
        CGRect(
            x: crop.minX + bounds.minX * crop.width,
            y: crop.minY + (1 - bounds.maxY) * crop.height,
            width: bounds.width * crop.width,
            height: bounds.height * crop.height
        ).intersection(crop)
    }
}

/// Keep word boundaries between OCR fragments and map each match back to
/// the original text so Vision can locate the first and last characters.
private nonisolated struct SearchText {
    private(set) var text = ""
    private let fragments: [TextRecognizer.Fragment]
    private var positions: [(fragment: Int, index: String.Index)] = []
    private var sourceRange: Range<Int>?

    init(
        _ fragments: [TextRecognizer.Fragment], for search: SmartRedaction, crop: CGRect,
        characterCenters: (TextRecognizer.Fragment) -> [CGFloat]?
    ) {
        self.fragments = fragments
        for (number, fragment) in fragments.enumerated() {
            let part = fragment.text
            let covered: Range<String.Index>?
            if case .sameText(let source) = search {
                covered = fragment.range(under: source, in: crop, characterCenters: characterCenters)
            } else {
                covered = nil
            }
            var separated = true
            for index in part.indices {
                var character = part[index]
                if character.isWhitespace {
                    separated = true
                    continue
                }
                // Vision can split the same email on either side of @.
                // Keep the original indices for locating the match.
                if case .sameText = search {
                    if character == "＠" { character = "@" }
                    if character == "@" || text.last == "@" { separated = false }
                }
                // Japanese names can be written with or without a space.
                if separated, let previous = text.last, previous.isASCII || character.isASCII {
                    text.append(" ")
                    positions.append((number, index))
                }
                if covered?.contains(index) == true {
                    sourceRange = (sourceRange?.lowerBound ?? positions.count)..<(positions.count + 1)
                }
                text.append(character)
                positions.append((number, index))
                separated = false
            }
        }
    }

    var sourceText: String? {
        guard let sourceRange else { return nil }
        return String(text.dropFirst(sourceRange.lowerBound).prefix(sourceRange.count))
    }

    func bounds(for range: Range<String.Index>) -> CGRect? {
        let lower = text.distance(from: text.startIndex, to: range.lowerBound)
        let upper = text.distance(from: text.startIndex, to: range.upperBound)
        // A word's midpoint can lie outside the source when only a prefix
        // is covered. Exclude that occurrence by its text position.
        if sourceRange?.contains(lower..<upper) == true { return nil }
        let first = positions[lower]
        let last = positions[upper - 1]
        var box = CGRect.null
        for index in first.fragment...last.fragment {
            let fragment = fragments[index]
            let text = fragment.text
            let start = index == first.fragment ? first.index : text.startIndex
            let end = index == last.fragment ? text.index(after: last.index) : text.endIndex
            guard let part = fragment.bounds(for: start..<end) else { return nil }
            box = box.union(part)
        }
        return box
    }
}

nonisolated struct PersonalInfoDetector {
    private let detector: NSDataDetector

    init() throws {
        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber, .address]
        detector = try NSDataDetector(types: types.rawValue)
    }

    func ranges(in text: String) -> [Range<String.Index>] {
        let input = text.replacingOccurrences(of: "＠", with: "@").replacingOccurrences(of: "’", with: "'")
        // OCR sometimes inserts spaces around @. Match those addresses in
        // the original string so the following ranges stay aligned.
        let spacedEmail = #/[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~’-]+(?:\s+[@＠]\s*|[@＠]\s+)[a-zA-Z0-9.-]+\.[a-zA-Z][a-zA-Z0-9-]+/#
        let emails = input.contains("@") ? text.ranges(of: spacedEmail) : []

        // Split off postal addresses before detection. Otherwise a trailing
        // "TEL 090" can be interpreted as part of the street address.
        let addresses = postalAddresses(in: text)

        func detect(_ range: Range<String.Index>) -> [Range<String.Index>] {
            guard !range.isEmpty else { return [] }
            let matches = detector.matches(in: input, range: NSRange(range, in: text))
            return matches.compactMap { match in
                if match.resultType == .link, match.url?.scheme != "mailto" { return nil }
                return Range(match.range, in: text)
            }
        }

        var ranges: [Range<String.Index>] = []
        var start = text.startIndex
        for field in (addresses + emails).sorted(by: { $0.lowerBound < $1.lowerBound }) where field.lowerBound >= start {
            ranges += detect(start..<field.lowerBound)
            ranges.append(field)
            start = field.upperBound
        }
        ranges += detect(start..<text.endIndex)
        return ranges
    }

    private func postalAddresses(in text: String) -> [Range<String.Index>] {
        guard text.contains("〒") else { return [] }
        let detected = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let streets = detected.compactMap { match in
            match.resultType == .address ? Range(match.range, in: text) : nil
        }
        // The system detector sometimes returns only the postcode. Keep
        // spaced block numbers and apartment names with the street as well.
        let address = #/
            〒\s*\d{3}[-−ー－]?\d{4}
            (?:\s*\p{Han}{2,3}[都道府県]
                (?:\s*[\p{Han}\p{Hiragana}\p{Katakana}々ー])*
                (?:\s+(?=\d))?[^\s、。,／/｜|：:（(・]*
                (?:\s+[^\s、。,／/｜|：:（(・]*号室)?
            )?
            /#
        // メール also occurs in building names such as グランメール205号室.
        // Look beyond the address for a separator or an actual email.
        let labels = text.ranges(of: #/
            \s*(?:電話|連絡先
                |メール(?:アドレス)?(?=\s*(?:[：:]|[a-zA-Z0-9.!\#$%&'*+/=?^_`’{|}~-]+\s*[@＠]))
                |(?i:TEL|FAX)(?=[\s:：]|\d{2,4}-)
                |[（(・](?=\s*\d))
            /#)
        return text.ranges(of: address).map { range in
            let street = streets.first { $0.overlaps(range) }
            let end = max(range.upperBound, street?.upperBound ?? range.upperBound)
            let label = labels.first { $0.overlaps(range.lowerBound..<end) }
            return range.lowerBound..<(label?.lowerBound ?? end)
        }
    }
}

private extension TextRecognizer.Fragment {
    /// Read the covered part of a line in context. A separate OCR pass on a
    /// tightly cropped box can mistake a clipped neighbour for another letter.
    nonisolated func range(
        under source: CGRect, in crop: CGRect, characterCenters: (Self) -> [CGFloat]?
    ) -> Range<String.Index>? {
        let line = SmartRedaction.imageRect(bounds, in: crop)
        guard source.intersects(line), source.minY <= line.midY, line.midY <= source.maxY else { return nil }
        if source.minX <= line.minX && source.maxX >= line.maxX { return text.startIndex..<text.endIndex }
        let centers = characterCenters(self) ?? estimatedCharacterCenters()
        let covered = zip(text.indices, centers).compactMap { index, center -> String.Index? in
            guard !text[index].isWhitespace else { return nil }
            let x = crop.minX + center * crop.width
            return source.minX <= x && x <= source.maxX ? index : nil
        }
        guard let first = covered.first, let last = covered.last else { return nil }
        return first..<text.index(after: last)
    }

    /// Accurate OCR can give every character of a word the same rectangle.
    /// If fast OCR cannot read it, divide only that shared span among its characters.
    private nonisolated func estimatedCharacterCenters() -> [CGFloat] {
        let boxes = text.indices.map { bounds(for: $0..<text.index(after: $0)) ?? bounds }
        var centers: [CGFloat] = []
        while centers.count < boxes.count {
            let start = centers.count
            let box = boxes[start]
            let end = boxes[start...].firstIndex { $0 != box } ?? boxes.endIndex
            let width = box.width / CGFloat(end - start)
            for offset in 0..<(end - start) {
                centers.append(box.minX + (CGFloat(offset) + 0.5) * width)
            }
        }
        return centers
    }
}
