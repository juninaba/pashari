// CGPath never changes, but this SDK does not mark it Sendable.
@preconcurrency import CoreGraphics
import Vision

/// The subjects found in an image, from left to right, and the way to cut
/// some of them out.
nonisolated struct FoundSubjects: Sendable {
    /// Their shapes in a unit square with the origin at the top-left corner.
    /// A single subject has the whole square: there is nothing to choose.
    let outlines: [CGPath]
    /// Takes indices into `outlines`. The result is as large as the image, so
    /// that marks and pins stay aligned with the subjects.
    let cut: @Sendable (Set<Int>) async throws -> CGImage
}

/// An actor, because Vision's results cannot be shared between threads, and
/// because its work must stay off the main one.
actor SubjectCutout {
    private let image: CGImage
    private let handler: VNImageRequestHandler
    private var observation: VNInstanceMaskObservation?

    private init(image: CGImage) {
        self.image = image
        handler = VNImageRequestHandler(cgImage: image)
    }

    static func find(in image: CGImage) async throws -> FoundSubjects {
        try await SubjectCutout(image: image).find()
    }

    private func find() throws -> FoundSubjects {
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let found = request.results?.first, !found.allInstances.isEmpty else {
            throw CaptureError.noSubject
        }
        observation = found
        let all = found.allInstances
        guard all.count > 1 else {
            let square = CGPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: nil)
            return FoundSubjects(outlines: [square]) { _ in try await self.cut(all) }
        }
        let subjects = try all
            .map { (instance: $0, outline: try Self.outline(of: $0, in: found)) }
            .sorted { $0.outline.boundingBox.minX < $1.outline.boundingBox.minX }
        let instances = subjects.map(\.instance)
        return FoundSubjects(outlines: subjects.map(\.outline)) { indices in
            try await self.cut(IndexSet(indices.map { instances[$0] }))
        }
    }

    private func cut(_ instances: IndexSet) throws -> CGImage {
        guard let observation else { throw CaptureError.noSubject }
        let mask = try observation.generateScaledMaskForImage(forInstances: instances, from: handler)
        return try CutoutEdge.cut(image, along: mask)
    }

    private static func outline(of instance: Int, in observation: VNInstanceMaskObservation) throws -> CGPath {
        let request = VNDetectContoursRequest()
        request.detectsDarkOnLight = false
        // The mask is black and white already.
        request.contrastAdjustment = 1
        let mask = try observation.generateMask(forInstances: [instance])
        try VNImageRequestHandler(cvPixelBuffer: mask).perform([request])
        // Vision's origin is at the bottom-left corner.
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 1)
        return request.results?.first?.normalizedPath.copy(using: &flip) ?? CGMutablePath()
    }
}
