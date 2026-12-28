import CoreGraphics
import Foundation

struct Screenshot: Equatable {
    let image: CGImage

    let scale: CGFloat

    let capturedAt: Date

    let screenFrame: CGRect?
    let isCutout: Bool

    init(image: CGImage, scale: CGFloat, capturedAt: Date, screenFrame: CGRect? = nil, isCutout: Bool = false) {
        self.image = image
        self.scale = scale
        self.capturedAt = capturedAt
        self.screenFrame = screenFrame
        self.isCutout = isCutout
    }

    var pointSize: CGSize {
        CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }

    func screenFrame(forImageRect rect: CGRect) -> CGRect? {
        screenFrame.map { frame in
            let xScale = frame.width / pointSize.width
            let yScale = frame.height / pointSize.height
            return CGRect(
                x: frame.minX + rect.minX * xScale,
                y: frame.maxY - rect.maxY * yScale,
                width: rect.width * xScale,
                height: rect.height * yScale
            )
        }
    }

    func cropped(to rect: CGRect) -> Screenshot? {
        let minX = max((rect.minX * scale).rounded(), 0)
        let minY = max((rect.minY * scale).rounded(), 0)
        let maxX = min((rect.maxX * scale).rounded(), CGFloat(image.width))
        let maxY = min((rect.maxY * scale).rounded(), CGFloat(image.height))
        guard maxX - minX >= 1, maxY - minY >= 1 else { return nil }

        let pixelRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        guard let croppedImage = image.cropping(to: pixelRect) else { return nil }
        let pointRect = pixelRect.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
        let croppedFrame = screenFrame(forImageRect: pointRect)
        return Screenshot(
            image: croppedImage, scale: scale, capturedAt: capturedAt, screenFrame: croppedFrame, isCutout: isCutout
        )
    }
}
