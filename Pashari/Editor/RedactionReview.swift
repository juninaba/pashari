import CoreGraphics
import Foundation

struct RedactionReview: CandidateReview {
    let terms: [String]
    let boxes: [CGRect]
    let message: String?
    var selected: Set<Int>
    var current = 0

    init(terms: [String] = [], boxes: [CGRect] = [], message: String? = nil) {
        self.terms = terms
        self.boxes = boxes
        self.message = message
        selected = Set(boxes.indices)
    }

    var count: Int { boxes.count }
    var currentBox: CGRect? { boxes.isEmpty ? nil : boxes[current] }

    var title: String {
        guard !terms.isEmpty else { return String(localized: "Find Same Text") }
        let quoted = terms.map { "“\($0)”" }.formatted(.list(type: .and))
        return boxes.isEmpty
            ? String(localized: "No new matches for \(quoted)")
            : String(localized: "Matches for \(quoted): \(count)")
    }

    func index(at point: CGPoint) -> Int? {
        boxes.firstIndex { $0.contains(point) }
    }
}
