import Vision

enum SubjectCutout {
    @concurrent
    static func removeBackground(from image: CGImage) async throws -> CGImage {
        let handler = VNImageRequestHandler(cgImage: image)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let subjects = request.results?.first, !subjects.allInstances.isEmpty else {
            throw CaptureError.noSubject
        }

        // As large as the image: with the canvas size kept, marks and pins
        // stay aligned with the subject.
        let mask = try subjects.generateScaledMaskForImage(forInstances: subjects.allInstances, from: handler)
        return try CutoutEdge.cut(image, along: mask)
    }
}
