import CoreGraphics

/// Where the guide goes next to the System Settings window. All rectangles
/// use AppKit's coordinates, with y growing upwards.
struct PermissionGuideLayout: Equatable {
    static let gap: CGFloat = 14
    static let arrowSize = CGSize(width: 240, height: 170)

    /// The card with the icon and the text.
    let cardFrame: CGRect
    /// Where the arrow goes that runs down from the card into the list, or
    /// nil when it would point elsewhere: from below the window into the
    /// second list, which is for audio only, or from a card that the edge of
    /// the screen has pushed aside.
    let arrowFrame: CGRect?

    /// Above the window if there is room, next to the list that counts, or
    /// else below it, so that the guide covers neither the switches nor the
    /// + button. A window as tall as the screen leaves no choice but to
    /// cover its bottom edge.
    init(cardSize: CGSize, settingsFrame: CGRect, visibleFrame: CGRect) {
        let above = settingsFrame.maxY + Self.gap
        let fitsAbove = above + cardSize.height <= visibleFrame.maxY
        let below = settingsFrame.minY - Self.gap - cardSize.height

        // The lists are on the right side of the window, beside the sidebar.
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
