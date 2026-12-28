import CoreGraphics

struct PermissionGuideLayout: Equatable {
    static let gap: CGFloat = 14
    static let arrowSize = CGSize(width: 240, height: 170)

    let cardFrame: CGRect
    let arrowFrame: CGRect?

    init(cardSize: CGSize, settingsFrame: CGRect, visibleFrame: CGRect) {
        let above = settingsFrame.maxY + Self.gap
        let fitsAbove = above + cardSize.height <= visibleFrame.maxY
        let below = settingsFrame.minY - Self.gap - cardSize.height

        let x = min(settingsFrame.maxX, visibleFrame.maxX) - cardSize.width
        cardFrame = CGRect(
            origin: CGPoint(
                x: max(x, visibleFrame.minX),
                y: fitsAbove ? above : max(below, visibleFrame.minY)
            ),
            size: cardSize
        )
        arrowFrame = fitsAbove && cardFrame.maxX == settingsFrame.maxX
            ? CGRect(
                x: cardFrame.minX + 60,
                y: cardFrame.minY - Self.arrowSize.height,
                width: Self.arrowSize.width,
                height: Self.arrowSize.height
            )
            : nil
    }
}
