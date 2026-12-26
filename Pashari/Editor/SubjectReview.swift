import CoreGraphics

/// Several subjects were found: the user picks the ones to keep before the
/// background goes. All of them are picked at first.
struct SubjectReview: CandidateReview {
    let subjects: FoundSubjects
    /// In image points.
    let outlines: [CGPath]
    var selected: Set<Int>
    var current = 0

    /// `area` is the part of the picture that was searched, in image points.
    init(subjects: FoundSubjects, area: CGRect) {
        self.subjects = subjects
        var transform = CGAffineTransform(translationX: area.minX, y: area.minY)
            .scaledBy(x: area.width, y: area.height)
        outlines = subjects.outlines.map { $0.copy(using: &transform) ?? $0 }
        selected = Set(outlines.indices)
    }

    var count: Int { outlines.count }
    var currentBox: CGRect { outlines[current].boundingBox }

    /// Thin subjects, such as a bicycle, are mostly gaps. A click in one
    /// counts too, unless another subject is right there.
    func index(at point: CGPoint) -> Int? {
        outlines.firstIndex { $0.contains(point) }
            ?? outlines.indices
            .filter { outlines[$0].boundingBox.contains(point) }
            .min { area(of: $0) < area(of: $1) }
    }

    private func area(of index: Int) -> CGFloat {
        let box = outlines[index].boundingBox
        return box.width * box.height
    }
}
