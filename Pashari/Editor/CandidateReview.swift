import CoreGraphics

/// Things found in the picture, shown on it for the user to pick from before
/// anything changes.
protocol CandidateReview {
    var count: Int { get }
    var selected: Set<Int> { get set }
    /// The candidate the arrow keys are on.
    var current: Int { get set }

    func index(at point: CGPoint) -> Int?
}

extension CandidateReview {
    mutating func advance(by offset: Int) {
        guard count > 0 else { return }
        current = (current + offset + count) % count
    }

    mutating func toggle(at point: CGPoint) {
        guard let index = index(at: point) else { return }
        current = index
        toggleCurrent()
    }

    mutating func toggleCurrent() {
        guard count > 0 else { return }
        selected.formSymmetricDifference([current])
    }

    mutating func toggleAll() {
        selected = selected.count == count ? [] : Set(0..<count)
    }
}
