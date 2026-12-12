import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

enum BackgroundRemover {
    @concurrent
    static func remove(from image: CGImage) async throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        try Task.checkCancellation()
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            throw CaptureError.noSubjectFound
        }

        let mask = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
        try Task.checkCancellation()
        return try apply(CIImage(cvPixelBuffer: mask, options: [.colorSpace: NSNull()]), to: image)
    }

    /// Apply Vision's soft mask to the original pixels to keep their colour
    /// space and any transparency already present in a window capture.
    nonisolated static func apply(_ mask: CIImage, to image: CGImage) throws -> CGImage {
        let input = CIImage(cgImage: image)
        let blend = CIFilter.blendWithMask()
        blend.inputImage = input
        blend.maskImage = mask
        blend.backgroundImage = CIImage(color: .clear)
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let output = blend.outputImage,
              let result = CIContext().createCGImage(output, from: input.extent, format: .RGBA8, colorSpace: colorSpace)
        else { throw CaptureError.cannotApplyEdits }
        return result
    }
}
