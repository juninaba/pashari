import CoreGraphics

struct AnnotationDocument: Equatable {
    var annotations: [Annotation] = []

    var cropRect: CGRect?

    var isEmpty: Bool {
        annotations.isEmpty && cropRect == nil
    }

    var nextCounterNumber: Int {
        let numbers = annotations.compactMap { annotation -> Int? in
            if case .counter(let number, _) = annotation.shape { number } else { nil }
        }
        return (numbers.max() ?? 0) + 1
    }

    func topmostAnnotation(at point: CGPoint) -> Annotation? {
        for index in annotations.indices.reversed() {
            let annotation = annotations[index]
            guard annotation.isHit(at: point) else { continue }
            if case .blur(let rect) = annotation.shape,
               !isBlur(rect, drawnNear: point, over: annotations[..<index])
            {
                continue
            }
            return annotation
        }
        return nil
    }

    private func isBlur(_ rect: CGRect, drawnNear point: CGPoint, over earlier: ArraySlice<Annotation>) -> Bool {
        let redactions = earlier.compactMap { annotation -> CGRect? in
            if case .redaction(let box) = annotation.shape { box } else { nil }
        }
        if redactions.contains(where: { $0.contains(point) }) { return false }
        let cutting = redactions.filter { $0.intersects(rect) }
        guard !cutting.isEmpty else { return true }
        let drawn = AnnotationRenderer.blurArea(rect, outside: cutting)
        let margin = drawn.copy(
            strokingWithWidth: Annotation.hitSlop * 2,
            lineCap: .square,
            lineJoin: .miter,
            miterLimit: 10
        )
        return drawn.contains(point) || margin.contains(point)
    }
}

struct History<State: Equatable> {
    private(set) var current: State
    private var undoStack: [State] = []
    private var redoStack: [State] = []

    init(_ initial: State) {
        current = initial
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    mutating func apply(_ state: State) {
        guard state != current else { return }
        undoStack.append(current)
        current = state
        redoStack.removeAll()
    }

    mutating func amend(_ state: State) {
        current = state
        redoStack.removeAll()
    }

    mutating func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(current)
        current = previous
    }

    mutating func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(current)
        current = next
    }
}
