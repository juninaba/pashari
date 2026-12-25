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
        try boxes(in: TextRecognizer.fragments(in: image), visibleRect: visibleRect, excluding: redactions, image: image) {
            TextRecognizer.characterBoxes(for: $0, in: image)
        }
    }

    func boxes(
        in fragments: [TextRecognizer.Fragment],
        visibleRect: CGRect,
        excluding redactions: [CGRect],
        image: CGImage? = nil,
        characterBoxes: (TextRecognizer.Fragment) -> [CGRect]? = { _ in nil }
    ) throws -> [CGRect] {
        let groups = TextRecognizer.rows(in: fragments).flatMap { self.groups(in: $0, crop: visibleRect) }
        let lines = try groups.map { group in
            try Task.checkCancellation()
            return SearchText(group, for: self, crop: visibleRect, characterBoxes: characterBoxes)
        }
        let found: [[SameTextSearch.Match]]
        switch self {
        case .personalInfo:
            let texts = lines.map { (String($0.characters), $0.frame) }
            found = try zip(texts, PersonalInfoDetector().ranges(in: texts)).map { line, matches in
                let text = line.0
                return matches.map {
                    let start = text.distance(from: text.startIndex, to: $0.lowerBound)
                    return .init(range: start..<start + text.distance(from: $0.lowerBound, to: $0.upperBound))
                }
            }
        case .sameText:
            let terms = Set(lines.compactMap(\.sourceText))
            guard !terms.isEmpty else { throw SearchError.noSourceText }
            let searches = terms.map(SameTextSearch.init)
            found = try lines.map { line in
                try Task.checkCancellation()
                var matches: [SameTextSearch.Match] = []
                for match in searches.flatMap({ $0.matches(in: line.characters) }) where !line.splitsCharacter(match.range) {
                    // Two readings of the source can find the same words.
                    if let index = matches.firstIndex(where: { $0.range == match.range }) {
                        matches[index].lostBefore = max(matches[index].lostBefore, match.lostBefore)
                        matches[index].lostAfter = max(matches[index].lostAfter, match.lostAfter)
                    } else {
                        matches.append(match)
                    }
                }
                // A single source can cover both "Smith" and "Alice Smith".
                // Keep one selectable match at the full name.
                return matches.filter { match in
                    !matches.contains { $0.range != match.range && $0.range.contains(match.range) }
                }
            }
        }

        var results: [CGRect] = []
        for (var line, matches) in zip(lines, found) {
            try Task.checkCancellation()
            for reading in matches {
                guard let match = line.match(for: reading.range, search: self, image: image, characterBoxes: characterBoxes)
                else { continue }
                var rect = Self.imageRect(match.bounds, in: visibleRect)
                let letterWidth = rect.height * 0.25
                rect.origin.x -= CGFloat(reading.lostBefore) * letterWidth
                rect.size.width += CGFloat(reading.lostBefore + reading.lostAfter) * letterWidth
                rect = rect.intersection(visibleRect)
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
    private(set) var characters: [Character] = []
    let frame: CGRect
    private let fragments: [TextRecognizer.Fragment]
    private var positions: [(fragment: Int, index: String.Index)] = []
    private var sourceRange: Range<Int>?
    private var cachedBoxes: [Int: [CGRect]] = [:]

    init(
        _ fragments: [TextRecognizer.Fragment], for search: SmartRedaction, crop: CGRect,
        characterBoxes: (TextRecognizer.Fragment) -> [CGRect]?
    ) {
        self.fragments = fragments
        frame = SmartRedaction.imageRect(fragments[0].bounds, in: crop)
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
                let character = part[index]
                if character.isWhitespace {
                    separated = true
                    continue
                }
                var folded = [character]
                // Keep boundaries between English words. Vision may insert
                // spaces around punctuation, where a Japanese name switches
                // scripts, or inside an email.
                if case .sameText = search {
                    folded = SameTextSearch.fold(character)
                    if separated, let previous = characters.last, let next = folded.first {
                        separated = [previous, next].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
                    }
                }
                if separated, !characters.isEmpty {
                    characters.append(" ")
                    positions.append((number, index))
                }
                if covered?.contains(index) == true {
                    sourceRange = (sourceRange?.lowerBound ?? positions.count)..<(positions.count + folded.count)
                }
                characters.append(contentsOf: folded)
                positions.append(contentsOf: folded.map { _ in (number, index) })
                separated = false
            }
        }
    }

    var sourceText: [Character]? {
        sourceRange.map { Array(characters[$0]) }
    }

    /// A search for Ⅰ must not stop inside Ⅱ. A space shares
    /// the position of the character after it.
    func splitsCharacter(_ range: Range<Int>) -> Bool {
        let (lower, upper) = (range.lowerBound, range.upperBound)
        return (lower > 0 && characters[lower - 1] != " " && positions[lower - 1] == positions[lower])
            || (upper < positions.count && positions[upper] == positions[upper - 1])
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

        /// Find vertical strips of background between adjacent characters.
        private func gaps(
            in image: CGImage, from left: CGFloat, to right: CGFloat, aboveComma: Bool = false
        ) -> [Range<Int>] {
            let height = CGFloat(image.height)
            let area = CGRect(
                x: left, y: (1 - bounds.maxY) * height,
                width: right - left, height: bounds.height * height * (aboveComma ? 0.5 : 1)
            ).integral
            guard let strip = image.cropping(to: area),
                  let context = CGContext(
                    data: nil, width: strip.width, height: strip.height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ), let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
            else { return [] }
            context.draw(strip, in: CGRect(x: 0, y: 0, width: strip.width, height: strip.height))
            let stride = context.bytesPerRow
            let origin = max(0, Int(area.minX))
            return withExtendedLifetime(context) {
                (0..<strip.width).split { x in
                    // Compare adjacent rows so a gentle background gradient
                    // doesn't look like a stroke of text.
                    (1..<strip.height).contains { y in
                        let offset = y * stride + x * 4
                        return (offset..<offset + 4).contains { abs(Int(pixels[$0]) - Int(pixels[$0 - stride])) > 4 }
                    }
                }.map { (origin + $0.startIndex)..<(origin + $0.endIndex) }
            }
        }

        /// After a comma the normal padding can obscure the previous
        /// field. Stop at the gap before the first digit.
        mutating func alignLeftEdge(before firstCharacter: CGRect, in image: CGImage) {
            let width = CGFloat(image.width)
            let lineHeight = bounds.height * CGFloat(image.height)
            let left = bounds.minX * width
            let right = min(firstCharacter.midX * width, left + lineHeight * 0.25)
            let start = left - lineHeight * 0.75
            // The blank area above the comma is wider than the narrow
            // gaps between digits, even in small type.
            let spaces = gaps(in: image, from: start, to: right, aboveComma: true)
            guard let gap = spaces.max(by: { $0.count < $1.count }) else { return }
            let edge = CGFloat(gap.lowerBound + gap.upperBound) / 2 / width
            bounds.size.width = bounds.maxX - edge
            bounds.origin.x = edge
            startsInsideWord = true
        }

        mutating func alignRightEdge(after lastCharacter: CGRect, in image: CGImage) {
            let width = CGFloat(image.width)
            let lineHeight = bounds.height * CGFloat(image.height)
            let right = bounds.maxX * width
            let left = max(lastCharacter.midX * width, right - lineHeight * 0.4)
            let gaps = gaps(in: image, from: left, to: right + lineHeight * 0.3)
            guard let gap = gaps.max(by: { $0.count < $1.count }),
                  CGFloat(gap.count) >= max(2, lineHeight * 0.12) else { return }
            let edge = CGFloat(gap.lowerBound + gap.upperBound) / 2
            bounds.size.width = edge / width - bounds.minX
            endsInsideWord = true
        }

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
        for range: Range<Int>, search: SmartRedaction, image: CGImage?,
        characterBoxes: (TextRecognizer.Fragment) -> [CGRect]?
    ) -> Match? {
        // A word's midpoint can lie outside the source when only a prefix
        // is covered. Exclude that occurrence by its text position.
        if sourceRange?.contains(range) == true { return nil }
        let first = positions[range.lowerBound]
        let last = positions[range.upperBound - 1]
        var match = Match()
        for index in first.fragment...last.fragment {
            let fragment = fragments[index]
            let text = fragment.text
            let start = index == first.fragment ? first.index : text.startIndex
            let end = index == last.fragment ? text.index(after: last.index) : text.endIndex
            let partialStart = text[..<start].last.map { $0.isLetter || $0.isNumber } ?? false
            let partialEnd = text[end...].first.map { $0.isLetter || $0.isNumber } ?? false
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
                if case .personalInfo = search, let image, text[..<start].last == ",", text[start].isNumber,
                   let digit = fragment.bounds(for: start..<text.index(after: start)) {
                    match.alignLeftEdge(before: digit, in: image)
                }
                if case .personalInfo = search, end < text.endIndex, let image,
                   let lastCharacter = fragment.bounds(for: text.index(before: end)..<end) {
                    match.alignRightEdge(after: lastCharacter, in: image)
                }
            }
        }
        return match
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
