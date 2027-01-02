import CoreGraphics

enum ThumbnailTear {
    static let depth: CGFloat = 10
    private static let bleed: CGFloat = 1

    private static let teeth: [CGPoint] = [
        CGPoint(x: 0, y: 5.5), CGPoint(x: 7, y: 3), CGPoint(x: 13, y: 6.5), CGPoint(x: 18, y: 4.5),
        CGPoint(x: 26, y: 9), CGPoint(x: 33, y: 5), CGPoint(x: 38, y: 7), CGPoint(x: 47, y: 2.5),
        CGPoint(x: 53, y: 5.5), CGPoint(x: 58, y: 4), CGPoint(x: 66, y: 8.5), CGPoint(x: 74, y: 4),
        CGPoint(x: 80, y: 6), CGPoint(x: 88, y: 2.5),
    ]
    private static let teethWidth: CGFloat = 95

    private static func points(in frame: CGRect) -> [CGPoint] {
        var points: [CGPoint] = []
        var start: CGFloat = 0
        while true {
            for tooth in teeth {
                let point = CGPoint(x: start + tooth.x, y: tooth.y)
                guard point.x < frame.width else {
                    let last = points.last ?? point
                    let part = point.x > last.x ? (frame.width - last.x) / (point.x - last.x) : 0
                    points.append(CGPoint(x: frame.width, y: last.y + (point.y - last.y) * part))
                    return points.map { CGPoint(x: frame.minX + $0.x, y: frame.minY + $0.y) }
                }
                points.append(point)
            }
            start += teethWidth
        }
    }

    static func edge(in frame: CGRect) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points(in: frame))
        return path
    }

    static func missingPart(of frame: CGRect) -> CGPath {
        let points = points(in: frame)
        let path = CGMutablePath()
        path.addLines(between: [
            CGPoint(x: frame.minX - bleed, y: frame.minY - bleed),
            CGPoint(x: frame.minX - bleed, y: points[0].y),
        ] + points + [
            CGPoint(x: frame.maxX + bleed, y: points[points.count - 1].y),
            CGPoint(x: frame.maxX + bleed, y: frame.minY - bleed),
        ])
        path.closeSubpath()
        return path
    }

    static func stripFrame(for frame: CGRect) -> CGRect {
        CGRect(x: frame.minX - bleed, y: frame.minY - bleed, width: frame.width + bleed * 2, height: depth + bleed)
    }

    static func strip(for frame: CGRect, colors: ThumbnailStyle.Colors) -> CGImage? {
        let scale: CGFloat = 2
        let strip = stripFrame(for: frame)
        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: Int((strip.width * scale).rounded(.up)),
                height: Int((strip.height * scale).rounded(.up)),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -strip.minX, y: -strip.minY)
        context.addPath(missingPart(of: frame))
        context.setFillColor(colors.paper)
        context.fillPath()
        context.addPath(edge(in: frame))
        context.setStrokeColor(colors.tornEdge)
        context.setLineWidth(0.75)
        context.setLineJoin(.round)
        context.strokePath()
        return context.makeImage()
    }

    static func torn(_ image: CGImage, shownIn pictureFrame: CGRect, of frame: CGRect) -> CGImage? {
        guard
            pictureFrame.width > 0, pictureFrame.height > 0,
            let space = image.colorSpace.flatMap({ $0.model == .rgb ? $0 : nil }) ?? CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.scaleBy(x: CGFloat(image.width) / pictureFrame.width, y: CGFloat(image.height) / pictureFrame.height)
        context.translateBy(x: -pictureFrame.minX, y: -pictureFrame.minY)
        context.addPath(missingPart(of: frame))
        context.setBlendMode(.clear)
        context.fillPath()
        return context.makeImage()
    }
}
