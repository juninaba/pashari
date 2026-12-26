import CoreGraphics

/// Suggestions stay out of the document until the user applies them.
struct RedactionReview: CandidateReview {
    let boxes: [CGRect]
    let message: String?
    var selected: Set<Int>
    var current = 0

    /// No boxes and no message while the search is running.
    init(boxes: [CGRect] = [], message: String? = nil) {
        self.boxes = boxes
        self.message = message
        selected = Set(boxes.indices)
    }

    var count: Int { boxes.count }
    var currentBox: CGRect? { boxes.isEmpty ? nil : boxes[current] }

    func index(at point: CGPoint) -> Int? {
        boxes.firstIndex { $0.contains(point) }
    }
}
