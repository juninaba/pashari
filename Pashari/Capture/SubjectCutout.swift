import CoreImage
import Vision

enum SubjectCutout {
    @concurrent
    static func removeBackground(from image: CGImage) async throws -> CGImage {
        let handler = VNImageRequestHandler(cgImage: image)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let mask = request.results?.first, !mask.allInstances.isEmpty else {
            throw CaptureError.noSubject
        }

        // Keep the canvas size so marks and pins stay aligned with the subject.
        let pixels = try mask.generateMaskedImage(
            ofInstances: mask.allInstances, from: handler, croppedToInstancesExtent: false
        )
        let cutout = CIImage(cvPixelBuffer: pixels)
        guard let result = CIContext().createCGImage(
            cutout, from: cutout.extent, format: .RGBA8, colorSpace: image.colorSpace
        ) else {
            throw CaptureError.cannotApplyEdits
        }
        return result
    }
}
