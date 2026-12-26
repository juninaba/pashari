import Foundation
import Vision

enum TextRecognizer {
    nonisolated struct Fragment {
        let text: String
        var bounds: CGRect
        /// Finds a part of the text. Its horizontal extent must match `bounds`.
        private let locate: ((Range<String.Index>) -> CGRect?)?

        init(_ text: String, _ bounds: CGRect, locate: ((Range<String.Index>) -> CGRect?)? = nil) {
            self.text = text
            self.bounds = bounds
            self.locate = locate
        }

        /// Use the full line height, including ascenders and descenders. Only
        /// the horizontal extent is needed from Vision, since it is the same
        /// in a scroll capture band and in the full image. Columns of a wide
        /// image map it when they join.
        func bounds(for range: Range<String.Index>) -> CGRect? {
            guard let locate, range != text.startIndex..<text.endIndex else { return bounds }
            guard let box = locate(range), !box.isEmpty else { return nil }
            return CGRect(x: box.minX, y: bounds.minY, width: box.width, height: bounds.height)
        }
    }

    private nonisolated static let bandEdgeMargin: CGFloat = 4
    private nonisolated static let replacementCoverageThreshold: CGFloat = 0.75

    nonisolated struct BandFragment {
        let fragment: Fragment
        let edgeDistance: CGFloat
    }

    nonisolated struct SkippedEdge {
        let bounds: CGRect
        let cut: Int
    }

    @concurrent
    static func recognize(_ image: CGImage) async throws -> String? {
        assemble(try fragments(in: image))
    }

    nonisolated static func fragments(in image: CGImage) throws -> [Fragment] {
        try Task.checkCancellation()
        let bands = tiles(forLength: image.height)
        guard bands.count > 1 else {
            return try recognizeBand(image)
        }

        var fragments: [BandFragment] = []
        var skippedEdges: [SkippedEdge] = []
        for band in bands {
            try Task.checkCancellation()
            let rect = CGRect(x: 0, y: band.lowerBound, width: image.width, height: band.count)
            guard let crop = image.cropping(to: rect) else { continue }
            let recognized = try autoreleasepool { try recognizeBand(crop) }
            skippedEdges.append(contentsOf: mergeBand(
                recognized,
                band: band,
                imageHeight: image.height,
                into: &fragments
            ))
        }

        // If a tall glyph touched synthetic cuts in adjacent bands and left no
        // surviving candidate, re-read once with a band centered on that cut.
        var triedBridges = Set(bands)
        for skipped in skippedEdges {
            guard !fragments.contains(where: { overlaps($0.fragment.bounds, skipped.bounds) }) else {
                continue
            }
            let bridge = bridgeBand(centeredAt: skipped.cut, height: bands[0].count, imageHeight: image.height)
            guard triedBridges.insert(bridge).inserted else { continue }
            try Task.checkCancellation()
            let rect = CGRect(x: 0, y: bridge.lowerBound, width: image.width, height: bridge.count)
            guard let crop = image.cropping(to: rect) else { continue }
            let recognized = try autoreleasepool { try recognizeBand(crop) }
            _ = mergeBand(recognized, band: bridge, imageHeight: image.height, into: &fragments)
        }
        return fragments.map(\.fragment)
    }

    private nonisolated static func recognizeBand(_ image: CGImage) throws -> [Fragment] {
        try recognizeColumns(in: image, reading: recognizeTile)
    }

    /// Detecting the language reads English and code correctly, where the
    /// Japanese model turns "(" into "（". But it can take a line that is mostly
    /// English, such as "Settings 設定", as English only and read "Settings E&r".
    /// Compare lines without any Japanese with the Japanese model's reading,
    /// which also finds short words that detection misses.
    private nonisolated static func recognizeTile(_ image: CGImage) throws -> [Fragment] {
        let readings = try read(image, with: .detectedLanguage)
        let japanese = readings.filter { containsJapanese($0.text) && !isMissingAtSign($0.text) }
        try Task.checkCancellation()
        // The time depends on the amount of text, so hide what is settled.
        let rest = covering(japanese.map(\.bounds), in: image) ?? image
        return comparing(readings, with: try read(rest, with: .japanese))
    }

    private nonisolated static func covering(_ boxes: [CGRect], in image: CGImage) -> CGImage? {
        guard !boxes.isEmpty, let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        context.draw(image, in: CGRect(origin: .zero, size: size))
        context.setFillColor(gray: 0.5, alpha: 1)
        // Both Vision and Core Graphics start at the bottom left.
        context.fill(boxes.map { box in
            CGRect(
                x: box.minX * size.width, y: box.minY * size.height,
                width: box.width * size.width, height: box.height * size.height
            )
        })
        return context.makeImage()
    }

    nonisolated static func comparing(_ readings: [Fragment], with japanese: [Fragment]) -> [Fragment] {
        var result = readings
        // The Japanese model can divide a line at a wide space. Once the piece
        // with Japanese has replaced the line, the other pieces are added.
        for line in japanese.filter({ containsJapanese($0.text) }) + japanese {
            let same = result.indices.filter { overlaps(result[$0].bounds, line.bounds) }
            if let index = same.first, same.count == 1, isMissingAtSign(result[index].text),
               line.text.count(where: { $0 == "@" }) > result[index].text.count(where: { $0 == "@" }),
               coveredWidthFraction(of: result[index].bounds, by: [line.bounds]) >= replacementCoverageThreshold {
                result[index] = line
                continue
            }
            if !containsJapanese(line.text), !same.isEmpty {
                // The other model gives a whole word one box, such as two
                // addresses with only a comma between them.
                for index in same { result[index] = result[index].located(by: line) }
                continue
            }
            guard same.allSatisfy({ index in
                let reading = result[index]
                let others = japanese.map(\.bounds).filter { piece in
                    overlaps(piece, reading.bounds) && !overlaps(piece, line.bounds)
                        && readings.count { overlaps(piece, $0.bounds) } == 1
                }
                return !containsJapanese(reading.text)
                    && coveredWidthFraction(of: reading.bounds, by: [line.bounds] + others) >= replacementCoverageThreshold
            }) else { continue }
            for index in same.reversed() { result.remove(at: index) }
            result.append(line)
        }
        return result
    }

    /// Language detection can take the "@" of an address for a letter.
    private nonisolated static func isMissingAtSign(_ text: String) -> Bool {
        text.replacing(/\.\s/, with: ".").split(separator: " ").contains {
            !$0.contains("@") && $0.contains(/[A-Za-z0-9]\.[A-Za-z]{2}/)
        }
    }

    /// Leaves out "ー" and "・": the Japanese model also reads dashes and
    /// bullets in English text as those. Counts Hangul, because the Japanese
    /// model would only garble a Korean line.
    private nonisolated static func containsJapanese(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3005...0x3007, 0x3012, 0x3041...0x3096, 0x30A1...0x30FA, 0x3400...0x4DBF, 0x4E00...0x9FFF,
                 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFF66...0xFF9D:
                true
            default:
                false
            }
        }
    }

    private nonisolated enum Model {
        case detectedLanguage, japanese, fast
    }

    private nonisolated static func read(_ image: CGImage, with model: Model) throws -> [Fragment] {
        let request = VNRecognizeTextRequest()
        request.revision = VNRecognizeTextRequestRevision3
        switch model {
        case .fast:
            request.recognitionLevel = .fast
        case .detectedLanguage, .japanese:
            // Japanese must come first, or Vision cannot read it at all.
            request.recognitionLanguages = ["ja-JP", "en-US"]
            request.automaticallyDetectsLanguage = model == .detectedLanguage
            // Correction more than doubles the time without reading the
            // mixed lines any better.
            request.usesLanguageCorrection = model == .detectedLanguage
        }
        try VNImageRequestHandler(cgImage: image).perform([request])

        return (request.results ?? []).compactMap { observation -> Fragment? in
            observation.topCandidates(1).first.map { candidate in
                Fragment(candidate.string, observation.boundingBox) { range in
                    try? candidate.boundingBox(for: range)?.boundingBox
                }
            }
        }
    }

    /// The fast recognizer gives character boxes. Only borrow its geometry
    /// when it agrees with the accurate reading of the same line.
    nonisolated static func characterBoxes(for fragment: Fragment, in image: CGImage) -> [CGRect]? {
        let bounds = fragment.bounds
        let height = CGFloat(image.height)
        let line = CGRect(
            x: 0, y: (1 - bounds.maxY) * height, width: CGFloat(image.width), height: bounds.height * height
        )
        let strip = line.insetBy(dx: 0, dy: -line.height / 2).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let crop = image.cropping(to: strip),
              let readings = try? autoreleasepool(invoking: { try read(crop, with: .fast) })
        else { return nil }
        // The strip spans the image width, so normalized x stays unchanged.
        let expected = CGRect(
            x: bounds.minX, y: (strip.maxY - line.maxY) / strip.height,
            width: bounds.width, height: line.height / strip.height
        )
        guard let reading = readings.first(where: { $0.text == fragment.text && overlaps($0.bounds, expected) })
        else { return nil }
        let text = reading.text
        let boxes = text.indices.compactMap { index -> CGRect? in
            if text[index].isWhitespace { return .null }
            guard let box = reading.bounds(for: index..<text.index(after: index)) else { return nil }
            return CGRect(x: box.minX, y: bounds.minY, width: box.width, height: bounds.height)
        }
        return boxes.count == text.count ? boxes : nil
    }

    nonisolated static func bridgeBand(centeredAt cut: Int, height: Int, imageHeight: Int) -> Range<Int> {
        let start = max(0, min(cut - height / 2, imageHeight - height))
        return start..<(start + height)
    }

    @discardableResult
    nonisolated static func mergeBand(
        _ fragments: [Fragment],
        band: Range<Int>,
        imageHeight: Int,
        into collected: inout [BandFragment]
    ) -> [SkippedEdge] {
        let bandHeight = CGFloat(band.count)
        let totalHeight = CGFloat(imageHeight)
        let isFirst = band.lowerBound == 0
        let isLast = band.upperBound == imageHeight
        let fullBottom = CGFloat(imageHeight - band.upperBound)

        var incoming: [BandFragment] = []
        var skipped: [SkippedEdge] = []
        for fragment in fragments {
            let bounds = fragment.bounds
            // Vision's origin is at the bottom left of the band.
            let bottomDistance = isLast ? CGFloat.infinity : bounds.minY * bandHeight
            let topDistance = isFirst ? CGFloat.infinity : (1 - bounds.maxY) * bandHeight
            let edgeDistance = min(bottomDistance, topDistance)
            let fullBounds = CGRect(
                x: bounds.minX,
                y: (fullBottom + bounds.minY * bandHeight) / totalHeight,
                width: bounds.width,
                height: (bounds.height * bandHeight) / totalHeight
            )
            // Skip fragments clipped by a synthetic band cut; the adjacent band sees them whole.
            if edgeDistance < bandEdgeMargin {
                let cut = bottomDistance < topDistance ? band.upperBound : band.lowerBound
                skipped.append(SkippedEdge(bounds: fullBounds, cut: cut))
                continue
            }
            var mapped = fragment
            mapped.bounds = fullBounds
            incoming.append(BandFragment(fragment: mapped, edgeDistance: edgeDistance))
        }

        // Two-pass replacement against the unmutated prior set: a prior fragment
        // is replaced when every overlapping incoming fragment is farther from
        // its cut (or a 1-to-1 incoming match is a wider strict superstring that
        // extends beyond the prior band's covered width), accepted consistently,
        // and collectively covers its width.
        let priorOverlaps: [[Int]] = collected.map { prior in
            incoming.indices.filter { overlaps(prior.fragment.bounds, incoming[$0].fragment.bounds) }
        }
        let incomingOverlaps: [[Int]] = incoming.map { candidate in
            collected.indices.filter { overlaps(collected[$0].fragment.bounds, candidate.fragment.bounds) }
        }

        var replaced: Set<Int> = Set(collected.indices.filter { priorIndex in
            let matching = priorOverlaps[priorIndex]
            guard !matching.isEmpty else { return false }
            let prior = collected[priorIndex]
            var isWiderSuperstring = false
            if matching.count == 1 {
                let incomingIndex = matching[0]
                let priorText = prior.fragment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let incomingText = incoming[incomingIndex].fragment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if incomingText.isEmpty || (incomingText != priorText && priorText.contains(incomingText)) {
                    return false
                }
                if incomingOverlaps[incomingIndex].count == 1 {
                    let priorCoverageOfIncoming = coveredWidthFraction(
                        of: incoming[incomingIndex].fragment.bounds,
                        by: [prior.fragment.bounds]
                    )
                    isWiderSuperstring = priorText.isEmpty
                        || (incomingText != priorText
                            && incomingText.contains(priorText)
                            && priorCoverageOfIncoming < replacementCoverageThreshold)
                }
            }
            guard isWiderSuperstring || matching.allSatisfy({ incoming[$0].edgeDistance > prior.edgeDistance }) else {
                return false
            }
            return coveredWidthFraction(
                of: prior.fragment.bounds,
                by: matching.map { incoming[$0].fragment.bounds }
            ) >= replacementCoverageThreshold
        })

        var changed = true
        while changed {
            changed = false
            for priorIndex in replaced {
                let allAccepted = priorOverlaps[priorIndex].allSatisfy { incomingIndex in
                    incomingOverlaps[incomingIndex].allSatisfy { replaced.contains($0) }
                }
                if !allAccepted {
                    replaced.remove(priorIndex)
                    changed = true
                }
            }
        }

        let keptPrior = collected.enumerated().compactMap { replaced.contains($0.offset) ? nil : $0.element }
        let keptIncoming = incoming.enumerated().compactMap { index, candidate in
            incomingOverlaps[index].allSatisfy { replaced.contains($0) } ? candidate : nil
        }
        collected = keptPrior + keptIncoming
        return skipped
    }

    private nonisolated static func coveredWidthFraction(of target: CGRect, by boxes: [CGRect]) -> CGFloat {
        guard target.width > 0 else { return 0 }
        let intervals: [(CGFloat, CGFloat)] = boxes.compactMap { box in
            let start = max(target.minX, box.minX)
            let end = min(target.maxX, box.maxX)
            return end > start ? (start, end) : nil
        }.sorted { $0.0 < $1.0 }
        var covered: CGFloat = 0
        var currentEnd: CGFloat = -.infinity
        for (start, end) in intervals {
            let effectiveStart = max(start, currentEnd)
            if end > effectiveStart {
                covered += end - effectiveStart
                currentEnd = end
            }
        }
        return covered / target.width
    }

    private nonisolated static func overlaps(_ first: CGRect, _ second: CGRect) -> Bool {
        let intersection = first.intersection(second)
        guard !intersection.isNull else { return false }
        let minWidth = min(first.width, second.width)
        let minHeight = min(first.height, second.height)
        guard minWidth > 0, minHeight > 0 else { return false }
        return intersection.width > minWidth / 2 && intersection.height > minHeight / 2
    }

    nonisolated static func assemble(_ fragments: [Fragment]) -> String? {
        let trimmed = fragments
            .compactMap { fragment -> Fragment? in
                let text = fragment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : Fragment(text, fragment.bounds)
            }
        let text = rows(in: trimmed).map { $0.map(\.text).joined(separator: " ") }.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }

    /// Keep the original fragments so a match spanning a row can still be
    /// located on the image. Vision's origin is at the bottom left.
    nonisolated static func rows(in fragments: [Fragment]) -> [[Fragment]] {
        let ordered = fragments.sorted { $0.bounds.midY > $1.bounds.midY }
        var rows: [[Fragment]] = []
        for fragment in ordered {
            if let first = rows.last?.first, shareRow(first.bounds, fragment.bounds) {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }

        return rows.map { $0.sorted { $0.bounds.minX < $1.bounds.minX } }
    }

    private nonisolated static func shareRow(_ first: CGRect, _ second: CGRect) -> Bool {
        let overlap = min(first.maxY, second.maxY) - max(first.minY, second.minY)
        return overlap > min(first.height, second.height) / 2
    }
}
