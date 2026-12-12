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
            TextRecognizer.characterBoxes(for: $0, in: image)
        }
    }

    func boxes(
        in fragments: [TextRecognizer.Fragment],
        visibleRect: CGRect,
        excluding redactions: [CGRect],
        characterBoxes: (TextRecognizer.Fragment) -> [CGRect]? = { _ in nil }
    ) throws -> [CGRect] {
        let groups = TextRecognizer.rows(in: fragments).flatMap { self.groups(in: $0, crop: visibleRect) }
        let lines = try groups.map { group in
            try Task.checkCancellation()
            return SearchText(group, for: self, crop: visibleRect, characterBoxes: characterBoxes)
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
        for var line in lines {
            try Task.checkCancellation()
            for range in ranges(line.text) {
                guard let match = line.match(for: range, search: self, characterBoxes: characterBoxes) else { continue }
                let rect = Self.imageRect(match.bounds, in: visibleRect)
                guard !rect.isEmpty, !redactions.contains(where: { $0.contains(rect) }) else { continue }

                let box = match.padded(rect).integral.intersection(visibleRect)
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
    private var cachedBoxes: [Int: [CGRect]] = [:]

    init(
        _ fragments: [TextRecognizer.Fragment], for search: SmartRedaction, crop: CGRect,
        characterBoxes: (TextRecognizer.Fragment) -> [CGRect]?
    ) {
        self.fragments = fragments
        for (number, fragment) in fragments.enumerated() {
            let part = fragment.text
            let covered: Range<String.Index>?
            if case .sameText(let source) = search {
                covered = fragment.range(under: source, in: crop) {
                    boxes(for: number, using: characterBoxes)
                }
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

    // Only run fast OCR once when a fragment contains several partial matches.
    private mutating func boxes(
        for index: Int, using recognize: (TextRecognizer.Fragment) -> [CGRect]?
    ) -> [CGRect] {
        if let cached = cachedBoxes[index] { return cached }
        let fragment = fragments[index]
        let boxes = recognize(fragment) ?? fragment.estimatedCharacterBoxes()
        cachedBoxes[index] = boxes
        return boxes
    }

    struct Match {
        var bounds = CGRect.null
        var startsInsideWord = false
        var endsInsideWord = false

        /// Leave room for imprecise OCR without padding over the next character.
        func padded(_ rect: CGRect) -> CGRect {
            let dx = max(2, rect.height * 0.25)
            let left = startsInsideWord ? 0 : dx
            let right = endsInsideWord ? 0 : dx
            return CGRect(x: rect.minX - left, y: rect.minY, width: rect.width + left + right, height: rect.height)
                .insetBy(dx: 0, dy: -max(2, rect.height * 0.15))
        }
    }

    mutating func match(
        for range: Range<String.Index>, search: SmartRedaction,
        characterBoxes: (TextRecognizer.Fragment) -> [CGRect]?
    ) -> Match? {
        let lower = text.distance(from: text.startIndex, to: range.lowerBound)
        let upper = text.distance(from: text.startIndex, to: range.upperBound)
        // A word's midpoint can lie outside the source when only a prefix
        // is covered. Exclude that occurrence by its text position.
        if sourceRange?.contains(lower..<upper) == true { return nil }
        let first = positions[lower]
        let last = positions[upper - 1]
        var match = Match()
        for index in first.fragment...last.fragment {
            let fragment = fragments[index]
            let text = fragment.text
            let start = index == first.fragment ? first.index : text.startIndex
            let end = index == last.fragment ? text.index(after: last.index) : text.endIndex
            let partialStart = text[..<start].last?.isWhitespace == false
            let partialEnd = text[end...].first?.isWhitespace == false
            if case .sameText = search, partialStart || partialEnd {
                if partialStart { match.startsInsideWord = true }
                if partialEnd { match.endsInsideWord = true }
                let characters = boxes(for: index, using: characterBoxes)
                let offset = text.distance(from: text.startIndex, to: start)
                // Vision can return the entire line for a space with no ink.
                for (character, box) in zip(text[start..<end], characters[offset...]) where !character.isWhitespace {
                    match.bounds = match.bounds.union(box)
                }
            } else {
                guard let part = fragment.bounds(for: start..<end) else { return nil }
                match.bounds = match.bounds.union(part)
            }
        }
        return match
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
                (?:\s+[^\s、。,／/｜|：:（(・]*(?:\s+\d+)?\s*号室)?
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
        under source: CGRect, in crop: CGRect, characterBoxes: () -> [CGRect]
    ) -> Range<String.Index>? {
        let line = SmartRedaction.imageRect(bounds, in: crop)
        guard source.intersects(line), source.minY <= line.midY, line.midY <= source.maxY else { return nil }
        if source.minX <= line.minX && source.maxX >= line.maxX { return text.startIndex..<text.endIndex }
        let covered = zip(text.indices, characterBoxes()).compactMap { index, box -> String.Index? in
            guard !text[index].isWhitespace else { return nil }
            let x = crop.minX + box.midX * crop.width
            return source.minX <= x && x <= source.maxX ? index : nil
        }
        guard let first = covered.first, let last = covered.last else { return nil }
        return first..<text.index(after: last)
    }

    /// Accurate OCR can give every character of a word the same rectangle.
    /// If fast OCR cannot read it, divide only that shared span among its characters.
    nonisolated func estimatedCharacterBoxes() -> [CGRect] {
        let boxes = text.indices.map { bounds(for: $0..<text.index(after: $0)) ?? bounds }
        var characters: [CGRect] = []
        while characters.count < boxes.count {
            let start = characters.count
            let box = boxes[start]
            let end = boxes[start...].firstIndex { $0 != box } ?? boxes.endIndex
            let width = box.width / CGFloat(end - start)
            for offset in 0..<(end - start) {
                let x = box.minX + CGFloat(offset) * width
                characters.append(CGRect(x: x, y: box.minY, width: width, height: box.height))
            }
        }
        return characters
    }
}
