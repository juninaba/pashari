import CoreGraphics

/// Suggestions stay out of the document until the user applies them.
struct RedactionReview {
    let boxes: [CGRect]
    let message: String?
    private(set) var selected: Set<Int>
    private(set) var current = 0

    /// No boxes and no message while the search is running.
    init(boxes: [CGRect] = [], message: String? = nil) {
        self.boxes = boxes
        self.message = message
        selected = Set(boxes.indices)
    }

    var currentBox: CGRect? { boxes.isEmpty ? nil : boxes[current] }

    mutating func advance(by offset: Int) {
        guard !boxes.isEmpty else { return }
        current = (current + offset + boxes.count) % boxes.count
    }

    mutating func toggle(at point: CGPoint) {
        guard let index = boxes.firstIndex(where: { $0.contains(point) }) else { return }
        current = index
        toggleCurrent()
    }

    mutating func toggleCurrent() {
        guard !boxes.isEmpty else { return }
        selected.formSymmetricDifference([current])
    }

    mutating func toggleAll() {
        selected = selected.count == boxes.count ? [] : Set(boxes.indices)
    }
}
