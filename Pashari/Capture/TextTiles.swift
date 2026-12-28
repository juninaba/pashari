import CoreGraphics
import Foundation

extension TextRecognizer {
    nonisolated static let maximumTileSide = 1400
    nonisolated static let tileOverlap = 240

    nonisolated static func tiles(forLength length: Int) -> [Range<Int>] {
        guard length > maximumTileSide else { return length > 0 ? [0..<length] : [] }
        let stride = maximumTileSide - tileOverlap
        let count = (length - tileOverlap + stride - 1) / stride
        let side = (length + (count - 1) * tileOverlap + count - 1) / count
        return (0..<count).map { index in
            let start = index * (length - side) / (count - 1)
            return start..<(start + side)
        }
    }

    nonisolated static func recognizeColumns(
        in image: CGImage, reading read: (CGImage) throws -> [Fragment]
    ) throws -> [Fragment] {
        let columns = tiles(forLength: image.width)
        guard columns.count > 1 else { return try read(image) }
        let size = CGSize(width: image.width, height: image.height)

        func fragments(in rect: CGRect) throws -> [Fragment] {
            try Task.checkCancellation()
            guard let crop = image.cropping(to: rect) else { return [] }
            return try autoreleasepool { try read(crop) }.map { $0.mapped(from: rect, in: size) }
        }

        var result: [Fragment] = []
        var previous: Range<Int>?
        for column in columns {
            let incoming = try fragments(in: CGRect(x: column.lowerBound, y: 0, width: column.count, height: image.height))
            defer { previous = column }
            guard let previous else {
                result = incoming
                continue
            }
            let overlap = CGFloat(column.lowerBound) / size.width...CGFloat(previous.upperBound) / size.width
            result = try joinColumns(result, incoming, overlap: overlap, imageSize: size) { line in
                let height = line.height * size.height
                let width = max(CGFloat(maximumTileSide), height * 40)
                let rect = CGRect(
                    x: (overlap.lowerBound + overlap.upperBound) / 2 * size.width - width / 2,
                    y: (1 - line.maxY) * size.height - height,
                    width: width, height: height * 3
                ).integral.intersection(CGRect(origin: .zero, size: size))
                return (try fragments(in: rect), rect.minX / size.width...rect.maxX / size.width)
            }
        }
        return result
    }

    nonisolated static func joinColumns(
        _ left: [Fragment], _ right: [Fragment], overlap: ClosedRange<CGFloat>, imageSize: CGSize,
        reread: (CGRect) throws -> (fragments: [Fragment], span: ClosedRange<CGFloat>)
    ) rethrows -> [Fragment] {
        let aspect = imageSize.height / imageSize.width
        var result: [Fragment] = []
        var completed: [CGRect] = []
        for line in lines(left, right, overlap: overlap, aspect: aspect) {
            let seam = Seam(overlap: overlap, aspect: aspect)
            if let joined = seam.join(line.left, line.right, isFirstReading: true) {
                result += joined
                continue
            }
            let bounds = (line.left + line.right).reduce(CGRect.null) { $0.union($1.bounds) }
            let (readings, span) = try reread(bounds)
            let middle = readings
                .filter { sameLine($0.bounds, bounds) && horizontalOverlap($0.bounds, bounds) > 0 }
                .sorted { $0.bounds.minX < $1.bounds.minX }
            let leftSeam = Seam(overlap: min(span.lowerBound, overlap.lowerBound)...overlap.upperBound, aspect: aspect)
            let rightSeam = Seam(overlap: overlap.lowerBound...max(span.upperBound, overlap.upperBound), aspect: aspect)
            if !middle.isEmpty,
               let start = line.left.isEmpty ? middle : leftSeam.join(line.left, middle),
               let joined = line.right.isEmpty ? start : rightSeam.join(start, line.right),
               (line.left + line.right).allSatisfy({
                   widestGap(in: $0.bounds, between: joined) <= $0.bounds.height * aspect * 3
               }) {
                result += joined
                completed += joined.map(\.bounds)
            } else {
                result += seam.joinByPosition(line.left, line.right)
            }
        }
        return removingParts(of: completed, from: result, aspect: aspect)
    }

    private nonisolated static func widestGap(in line: CGRect, between fragments: [Fragment]) -> CGFloat {
        var gap: CGFloat = 0
        var end = line.minX
        for bounds in fragments.map(\.bounds).sorted(by: { $0.minX < $1.minX }) where bounds.minX < line.maxX {
            gap = max(gap, bounds.minX - end)
            end = max(end, bounds.maxX)
        }
        return max(gap, line.maxX - end)
    }

    private nonisolated static func removingParts(
        of lines: [CGRect], from fragments: [Fragment], aspect: CGFloat
    ) -> [Fragment] {
        guard !lines.isEmpty else { return fragments }
        var kept: [Fragment] = []
        for fragment in fragments.sorted(by: { $0.bounds.width > $1.bounds.width }) {
            let bounds = fragment.bounds
            let isPart = kept.contains { other in
                let outside = bounds.width - horizontalOverlap(other.bounds, bounds)
                return (lines.contains(other.bounds) || lines.contains(bounds)) && sameLine(other.bounds, bounds)
                    && outside <= min(bounds.height * aspect, bounds.width / 4)
            }
            if !isPart { kept.append(fragment) }
        }
        return kept
    }

    private nonisolated static func lines(
        _ left: [Fragment], _ right: [Fragment], overlap: ClosedRange<CGFloat>, aspect: CGFloat
    ) -> [(left: [Fragment], right: [Fragment])] {
        func isSliver(_ bounds: CGRect, at cut: CGFloat) -> Bool {
            let height = bounds.height * aspect
            return bounds.width < height && bounds.minX - height / 4 <= cut && cut <= bounds.maxX + height / 4
        }
        func isSameText(_ left: CGRect, _ right: CGRect) -> Bool {
            if isSliver(left, at: overlap.upperBound) || isSliver(right, at: overlap.lowerBound) {
                return verticalOverlap(left, right) > min(left.height, right.height) / 2
                    && horizontalOverlap(left, right) > -max(left.height, right.height) * aspect / 2
            }
            return sameLine(left, right) && horizontalOverlap(left, right) > 0
        }

        var lines: [(left: [Fragment], right: [Fragment])] = left.map { ([$0], []) }
        for fragment in right {
            var line: (left: [Fragment], right: [Fragment]) = ([], [fragment])
            lines.removeAll { other in
                guard other.left.contains(where: { isSameText($0.bounds, fragment.bounds) }) else { return false }
                line.left += other.left
                line.right += other.right
                return true
            }
            lines.append(line)
        }
        return lines.map { line in
            (line.left.sorted { $0.bounds.minX < $1.bounds.minX }, line.right.sorted { $0.bounds.minX < $1.bounds.minX })
        }
    }

    private nonisolated static func sameLine(_ first: CGRect, _ second: CGRect) -> Bool {
        verticalOverlap(first, second) > max(first.height, second.height) / 2
            || abs(first.midY - second.midY) < min(first.height, second.height) / 4
    }

    private nonisolated static func verticalOverlap(_ first: CGRect, _ second: CGRect) -> CGFloat {
        min(first.maxY, second.maxY) - max(first.minY, second.minY)
    }

    private nonisolated static func horizontalOverlap(_ first: CGRect, _ second: CGRect) -> CGFloat {
        min(first.maxX, second.maxX) - max(first.minX, second.minX)
    }
}

private nonisolated struct Seam {
    typealias Fragment = TextRecognizer.Fragment

    let overlap: ClosedRange<CGFloat>
    let aspect: CGFloat
    var isMirrored = false

    func join(_ left: [Fragment], _ right: [Fragment], isFirstReading: Bool = false) -> [Fragment]? {
        let height = lineHeight(left + right)
        let margin = height / 4
        let isLeftCut = left.contains { $0.bounds.maxX >= overlap.upperBound - margin }
        let isRightCut = right.contains { $0.bounds.minX <= overlap.lowerBound + margin }
        guard let leftSpan = span(left), let rightSpan = span(right) else {
            return isLeftCut || isRightCut ? nil : left + right
        }

        let leftCharacters = characters(in: left, height: height)
        let rightCharacters = characters(in: right, height: height)
        let tolerance = height / 2
        let isLeftReversed = !isMirrored && isUpsideDown(leftCharacters)
        let isRightReversed = !isMirrored && isUpsideDown(rightCharacters)
        if !isFirstReading, isLeftReversed, isRightReversed {
            return Seam(overlap: (1 - overlap.upperBound)...(1 - overlap.lowerBound), aspect: aspect, isMirrored: true)
                .join(right.reversed().map(\.mirrored), left.reversed().map(\.mirrored))?
                .reversed().map(\.mirrored)
        }
        let isWholeOnLeft = !isLeftCut && !isLeftReversed && covers(left, rightCharacters)
            && leftSpan.lowerBound <= rightSpan.lowerBound + tolerance
            && leftSpan.upperBound >= rightSpan.upperBound - tolerance
        let isWholeOnRight = !isRightCut && !isRightReversed && covers(right, leftCharacters)
            && rightSpan.lowerBound <= leftSpan.lowerBound + tolerance
            && rightSpan.upperBound >= leftSpan.upperBound - tolerance
        if isWholeOnLeft, isWholeOnRight {
            let leftMargin = overlap.upperBound - leftSpan.upperBound
            let rightMargin = rightSpan.lowerBound - overlap.lowerBound
            return leftMargin >= rightMargin ? left : right
        }
        if isWholeOnLeft { return left }
        if isWholeOnRight { return right }

        guard !isLeftReversed, !isRightReversed else { return nil }
        let minimum = overlap.upperBound - overlap.lowerBound > height * 4 ? 3 : 2
        guard let run = commonRun(leftCharacters, rightCharacters, height: height), run.count >= minimum else {
            return nil
        }
        if isFirstReading, hasConflict(beside: run, leftCharacters, rightCharacters, height: height) { return nil }
        let middle = (run.count - 2) / 2
        let splits = (0..<(run.count - 1)).sorted { abs($0 - middle) < abs($1 - middle) }
        let split = splits.first { offset in
            leftCharacters[run.left + offset].endsBox && rightCharacters[run.right + offset].endsBox
        } ?? middle
        return splice(
            left, through: leftCharacters[run.left + split],
            right, after: rightCharacters[run.right + split], from: rightCharacters[run.right + split + 1]
        )
    }

    private func covers(_ fragments: [Fragment], _ glyphs: [Glyph]) -> Bool {
        glyphs.filter { glyph in
            !fragments.contains { $0.bounds.minX <= glyph.midX && glyph.midX <= $0.bounds.maxX }
        }.count <= 2
    }

    private func hasConflict(
        beside run: (left: Int, right: Int, count: Int), _ left: [Glyph], _ right: [Glyph], height: CGFloat
    ) -> Bool {
        let shared = (overlap.lowerBound + height)...max(overlap.lowerBound + height, overlap.upperBound - height)
        func keys(_ glyphs: ArraySlice<Glyph>) -> [String] {
            glyphs.filter { shared.contains($0.midX) }.map(\.key)
        }
        return [
            (keys(left[..<run.left]), keys(right[..<run.right])),
            (keys(left[(run.left + run.count)...]), keys(right[(run.right + run.count)...])),
        ].contains { first, second in
            let count = max(first.count, second.count)
            let common = first.count - second.difference(from: first).removals.count
            return count >= 4 && common * 2 < count || first.count { $0 == "," } != second.count { $0 == "," }
        }
    }

    func joinByPosition(_ left: [Fragment], _ right: [Fragment]) -> [Fragment] {
        guard let leftSpan = span(left), let rightSpan = span(right) else { return left + right }
        let height = lineHeight(left + right)
        let middle = (max(overlap.lowerBound, rightSpan.lowerBound) + min(overlap.upperBound, leftSpan.upperBound)) / 2
        let leftCharacters = characters(in: left, height: height)
        let rightCharacters = characters(in: right, height: height)
        guard !isUpsideDown(leftCharacters), !isUpsideDown(rightCharacters),
              let last = leftCharacters.last(where: { $0.midX <= middle }),
              let next = rightCharacters.firstIndex(where: { $0.midX > middle })
        else { return left + right }
        return splice(
            left, through: last,
            right, after: next > 0 ? rightCharacters[next - 1] : nil, from: rightCharacters[next]
        )
    }

    private func isUpsideDown(_ glyphs: [Glyph]) -> Bool {
        zip(glyphs, glyphs.dropFirst()).contains { $0.fragment == $1.fragment && $0.midX > $1.midX + ($0.maxX - $0.minX) / 2 }
    }

    private func splice(
        _ left: [Fragment], through last: Glyph, _ right: [Fragment], after previous: Glyph?, from next: Glyph
    ) -> [Fragment] {
        let leftFragment = left[last.fragment]
        let start = leftFragment.slice(
            leftFragment.text.startIndex..<leftFragment.text.index(after: last.index),
            clippedTo: -.infinity...last.maxX
        )
        let rightFragment = right[next.fragment]
        let rest = right[(next.fragment + 1)...]
        guard let previous, previous.fragment == next.fragment else {
            return left[..<last.fragment] + [start, rightFragment] + rest
        }
        let end = rightFragment.slice(
            rightFragment.text.index(after: previous.index)..<rightFragment.text.endIndex,
            clippedTo: next.minX...(.infinity)
        )
        return left[..<last.fragment] + [start.joined(with: end)] + rest
    }

    private struct Glyph {
        let fragment: Int
        let index: String.Index
        let key: String
        let minX: CGFloat
        let maxX: CGFloat
        let endsBox: Bool
        var midX: CGFloat { (minX + maxX) / 2 }
    }

    private func characters(in fragments: [Fragment], height: CGFloat) -> [Glyph] {
        let area = (overlap.lowerBound - height)...(overlap.upperBound + height)
        return fragments.enumerated().flatMap { number, fragment -> [Glyph] in
            let text = fragment.text
            let boxes = fragment.characterBoxes()
            let estimated = fragment.estimatedCharacterBoxes()
            return zip(text.indices, boxes.indices).compactMap { index, offset in
                let box = estimated[offset]
                guard !text[index].isWhitespace, area.contains(box.midX) else { return nil }
                return Glyph(
                    fragment: number, index: index,
                    key: text[index].key,
                    minX: box.minX, maxX: box.maxX,
                    endsBox: offset + 1 == boxes.count || boxes[offset + 1] != boxes[offset]
                )
            }
        }
    }

    private func commonRun(
        _ left: [Glyph], _ right: [Glyph], height: CGFloat
    ) -> (left: Int, right: Int, count: Int)? {
        var best: (left: Int, right: Int, count: Int)?
        var bestScore = -CGFloat.infinity
        var previous = [(count: Int, distance: CGFloat)](repeating: (0, 0), count: right.count + 1)
        for leftIndex in left.indices {
            var current = [(count: Int, distance: CGFloat)](repeating: (0, 0), count: right.count + 1)
            for rightIndex in right.indices {
                let distance = abs(left[leftIndex].midX - right[rightIndex].midX)
                guard left[leftIndex].key == right[rightIndex].key, distance <= height * 1.5 else { continue }
                let count = previous[rightIndex].count + 1
                let total = previous[rightIndex].distance + distance
                current[rightIndex + 1] = (count, total)
                let score = CGFloat(count) - 5 * total / CGFloat(count) / height
                if score > bestScore {
                    bestScore = score
                    best = (leftIndex - count + 1, rightIndex - count + 1, count)
                }
            }
            previous = current
        }
        return best
    }

    private func lineHeight(_ fragments: [Fragment]) -> CGFloat {
        (fragments.map(\.bounds.height).max() ?? 0) * aspect
    }

    private func span(_ fragments: [Fragment]) -> ClosedRange<CGFloat>? {
        guard let start = fragments.map(\.bounds.minX).min(), let end = fragments.map(\.bounds.maxX).max() else { return nil }
        return start...end
    }
}

extension TextRecognizer.Fragment {
    nonisolated func mapped(from rect: CGRect, in size: CGSize) -> Self {
        func map(_ box: CGRect) -> CGRect {
            CGRect(
                x: (rect.minX + box.minX * rect.width) / size.width,
                y: (size.height - rect.maxY + box.minY * rect.height) / size.height,
                width: box.width * rect.width / size.width,
                height: box.height * rect.height / size.height
            )
        }
        return Self(text, map(bounds)) { range in bounds(for: range).map(map) }
    }

    nonisolated var mirrored: Self {
        func flip(_ box: CGRect) -> CGRect {
            CGRect(x: 1 - box.maxX, y: box.minY, width: box.width, height: box.height)
        }
        return Self(text, flip(bounds)) { range in bounds(for: range).map(flip) }
    }

    nonisolated func slice(_ range: Range<String.Index>, clippedTo span: ClosedRange<CGFloat>) -> Self {
        guard range != text.startIndex..<text.endIndex else { return self }
        func clip(_ box: CGRect) -> CGRect {
            let start = max(box.minX, span.lowerBound)
            let end = min(box.maxX, span.upperBound)
            return end > start ? CGRect(x: start, y: box.minY, width: end - start, height: box.height) : box
        }
        let part = String(text[range])
        let start = range.lowerBound.utf16Offset(in: text)
        return Self(part, clip(bounds)) { range in
            let lower = String.Index(utf16Offset: start + range.lowerBound.utf16Offset(in: part), in: text)
            let upper = String.Index(utf16Offset: start + range.upperBound.utf16Offset(in: part), in: text)
            return bounds(for: lower..<upper).map(clip)
        }
    }

    nonisolated func joined(with next: Self) -> Self {
        let line = text + next.text
        let split = text.utf16.count
        return Self(line, bounds.union(next.bounds)) { range in
            let lower = range.lowerBound.utf16Offset(in: line)
            let upper = range.upperBound.utf16Offset(in: line)
            var result = CGRect.null
            for (fragment, start, end) in [
                (self, lower, min(upper, split)), (next, max(lower, split) - split, upper - split),
            ] where start < end {
                let part = String.Index(utf16Offset: start, in: fragment.text)
                    ..< String.Index(utf16Offset: end, in: fragment.text)
                if fragment.text[part].allSatisfy(\.isWhitespace) { continue }
                guard let box = fragment.bounds(for: part) else { return nil }
                result = result.union(box)
            }
            return result.isNull ? nil : result
        }
    }

    nonisolated func located(by other: Self) -> Self {
        let characters = text.indices.filter { !text[$0].isWhitespace }
        let others = other.text.indices.filter { !other.text[$0].isWhitespace }
        let changes = others.map { other.text[$0].key }.difference(from: characters.map { text[$0].key })
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in changes {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        guard (removed.count + inserted.count) * 4 <= characters.count else { return self }
        let positions = Dictionary(uniqueKeysWithValues: zip(
            characters.indices.filter { !removed.contains($0) }, others.indices.filter { !inserted.contains($0) }
        ))
        func box(_ offset: Int) -> CGRect? {
            positions[offset].flatMap { other.bounds(for: others[$0]..<other.text.index(after: others[$0])) }
        }
        let corrections: [Character: [Character]] = [".": [",", "、"], "-": ["="]]
        var result = text
        for offset in characters.indices.reversed() {
            let index = characters[offset]
            if removed.contains(offset), let candidates = corrections[text[index]] {
                let place = offset - removed.count { $0 < offset }
                let right = inserted.sorted().first { insertion in
                    candidates.contains(other.text[others[insertion]]) && insertion - inserted.count { $0 < insertion } == place
                }
                if let right { result.replaceSubrange(index...index, with: String(other.text[others[right]])) }
            }
            guard offset > 0, text.index(after: characters[offset - 1]) == index,
                  let before = positions[offset - 1], positions[offset] == before + 1,
                  other.text.index(after: others[before]) != others[before + 1] else { continue }
            let words = [text[..<index].split(separator: " ").last, text[index...].split(separator: " ").first]
            if text[characters[offset - 1]].isNumber && text[index].isNumber || words.allSatisfy({ $0?.contains("@") == true }) {
                result.insert(" ", at: index)
            }
        }
        let letters = result.indices.filter { !result[$0].isWhitespace }
        let known = characters.indices.lazy.compactMap { box($0)?.midX }
        let isReversed = (known.first ?? 0) > (known.last ?? 0)
        let (lineStart, lineEnd) = isReversed ? (bounds.maxX, bounds.minX) : (bounds.minX, bounds.maxX)
        return Self(result, bounds) { range in
            guard let first = letters.firstIndex(where: { range.contains($0) }),
                  let last = letters.lastIndex(where: { range.contains($0) }) else { return nil }
            func edge(_ x: CGFloat) -> CGRect { CGRect(x: x, y: bounds.minY, width: 0, height: bounds.height) }
            let start = box(first) ?? edge(
                characters[..<first].indices.reversed().lazy.compactMap { box($0)?.midX }.first ?? lineStart
            )
            let end = box(last) ?? edge(
                characters[(last + 1)...].indices.lazy.compactMap { box($0)?.midX }.first ?? lineEnd
            )
            return start.union(end)
        }
    }

    nonisolated func characterBoxes() -> [CGRect] {
        text.indices.map { bounds(for: $0..<text.index(after: $0)) ?? bounds }
    }

    nonisolated func estimatedCharacterBoxes() -> [CGRect] {
        let boxes = characterBoxes()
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

private extension Character {
    nonisolated var key: String { String(self).precomposedStringWithCompatibilityMapping.lowercased() }
}
