import Foundation
import Vision

enum TextRecognizer {
    typealias Fragment = (text: String, bounds: CGRect)

    /// Tall images (such as scroll captures) are split into overlapping bands
    /// so Vision does not scale small text below its detection threshold.
    nonisolated static let maximumBandHeight = 2400
    nonisolated static let bandOverlap = 240
    private nonisolated static let bandEdgeMargin: CGFloat = 4

    nonisolated struct BandFragment {
        let fragment: Fragment
        let edgeDistance: CGFloat
    }

    @concurrent
    static func recognize(_ image: CGImage) async throws -> String? {
        let bands = bands(forHeight: image.height)
        guard bands.count > 1 else {
            return assemble(try recognizeBand(image))
        }

        var fragments: [BandFragment] = []
        for band in bands {
            try Task.checkCancellation()
            let rect = CGRect(x: 0, y: band.lowerBound, width: image.width, height: band.count)
            guard let crop = image.cropping(to: rect) else { continue }
            mergeBand(try recognizeBand(crop), band: band, imageHeight: image.height, into: &fragments)
        }
        return assemble(fragments.map(\.fragment))
    }

    private nonisolated static func recognizeBand(_ image: CGImage) throws -> [Fragment] {
        let request = VNRecognizeTextRequest()
        request.revision = VNRecognizeTextRequestRevision3
        request.recognitionLevel = .accurate
        // The Japanese model also recognizes Latin characters in mixed-script lines.
        request.recognitionLanguages = ["ja-JP", "en-US"]
        try VNImageRequestHandler(cgImage: image).perform([request])

        return (request.results ?? []).compactMap { observation -> Fragment? in
            observation.topCandidates(1).first.map { ($0.string, observation.boundingBox) }
        }
    }

    nonisolated static func bands(forHeight height: Int) -> [Range<Int>] {
        guard height > 0 else { return [] }
        guard height > maximumBandHeight else { return [0..<height] }

        let stride = maximumBandHeight - bandOverlap
        var result: [Range<Int>] = []
        var top = 0
        while true {
            let bottom = top + maximumBandHeight
            if bottom >= height {
                result.append((height - maximumBandHeight)..<height)
                return result
            }
            result.append(top..<bottom)
            top += stride
        }
    }

    nonisolated static func mergeBand(
        _ fragments: [Fragment],
        band: Range<Int>,
        imageHeight: Int,
        into collected: inout [BandFragment]
    ) {
        let bandHeight = CGFloat(band.count)
        let totalHeight = CGFloat(imageHeight)
        let isFirst = band.lowerBound == 0
        let isLast = band.upperBound == imageHeight
        let fullBottom = CGFloat(imageHeight - band.upperBound)
        var prior = collected
        var added: [BandFragment] = []

        for fragment in fragments {
            let bounds = fragment.bounds
            // Vision's origin is at the bottom left of the band.
            let bottomDistance = isLast ? CGFloat.infinity : bounds.minY * bandHeight
            let topDistance = isFirst ? CGFloat.infinity : (1 - bounds.maxY) * bandHeight
            let edgeDistance = min(bottomDistance, topDistance)
            // Skip fragments clipped by a synthetic band cut; the adjacent band sees them whole.
            if edgeDistance < bandEdgeMargin { continue }

            let fullBounds = CGRect(
                x: bounds.minX,
                y: (fullBottom + bounds.minY * bandHeight) / totalHeight,
                width: bounds.width,
                height: (bounds.height * bandHeight) / totalHeight
            )
            let overlapping = prior.indices.filter { overlaps(prior[$0].fragment.bounds, fullBounds) }
            if overlapping.isEmpty {
                added.append(BandFragment(fragment: (fragment.text, fullBounds), edgeDistance: edgeDistance))
            } else if overlapping.allSatisfy({ edgeDistance > prior[$0].edgeDistance }) {
                for index in overlapping.reversed() {
                    prior.remove(at: index)
                }
                added.append(BandFragment(fragment: (fragment.text, fullBounds), edgeDistance: edgeDistance))
            }
        }
        collected = prior + added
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
        let ordered = fragments
            .compactMap { fragment -> Fragment? in
                let text = fragment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : (text, fragment.bounds)
            }
            .sorted { $0.bounds.midY > $1.bounds.midY } // Vision's origin is at the bottom left.

        var rows: [[Fragment]] = []
        for fragment in ordered {
            if let first = rows.last?.first, shareRow(first.bounds, fragment.bounds) {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }

        let text = rows.map { row in
            row.sorted { $0.bounds.minX < $1.bounds.minX }.map(\.text).joined(separator: " ")
        }.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }

    private nonisolated static func shareRow(_ first: CGRect, _ second: CGRect) -> Bool {
        let overlap = min(first.maxY, second.maxY) - max(first.minY, second.minY)
        return overlap > min(first.height, second.height) / 2
    }
}
