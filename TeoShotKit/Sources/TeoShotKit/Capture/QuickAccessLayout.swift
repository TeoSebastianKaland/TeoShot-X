import CoreGraphics
import Foundation

/// Placement math for the Quick Access panel: anchored to the bottom-left
/// corner, as tall as its cards need, and never taller than the screen —
/// past that the cards scroll inside it.
public struct QuickAccessLayout: Equatable, Sendable {
    public var cardSize: CGSize
    public var cardSpacing: CGFloat
    /// Room around the cards so their shadows aren't clipped by the panel.
    public var contentPadding: CGFloat
    /// Gap between the cards and the visible frame's corner.
    public var cornerMargin: CGFloat

    public init(
        cardSize: CGSize, cardSpacing: CGFloat, contentPadding: CGFloat, cornerMargin: CGFloat
    ) {
        self.cardSize = cardSize
        self.cardSpacing = cardSpacing
        self.contentPadding = contentPadding
        self.cornerMargin = cornerMargin
    }

    /// Height of the whole stack including its padding, however tall.
    public func contentHeight(cardCount: Int) -> CGFloat {
        let count = CGFloat(max(cardCount, 1))
        return count * cardSize.height + (count - 1) * cardSpacing + contentPadding * 2
    }

    /// Bottom-left-origin screen frame. `visibleFrame` excludes the menu bar
    /// and Dock, so the panel's top edge stops below the menu bar.
    public func panelFrame(cardCount: Int, visibleFrame: CGRect) -> CGRect {
        let origin = CGPoint(
            x: visibleFrame.minX + cornerMargin - contentPadding,
            y: visibleFrame.minY + cornerMargin - contentPadding
        )
        let available = visibleFrame.maxY - origin.y
        return CGRect(
            origin: origin,
            size: CGSize(
                width: cardSize.width + contentPadding * 2,
                height: min(contentHeight(cardCount: cardCount), available)
            )
        )
    }
}
