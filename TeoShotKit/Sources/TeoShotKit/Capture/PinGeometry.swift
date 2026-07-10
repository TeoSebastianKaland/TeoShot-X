import CoreGraphics
import Foundation

/// Placement math for pinned captures: a SMALL floating reference tucked
/// into the top-right corner (CleanShot-like), scaled down hard from the
/// capture's point size, cascaded so consecutive pins don't stack
/// invisibly. The user resizes when they want it bigger.
public enum PinGeometry {
    /// Successive pins step down-left by this much.
    public static let cascadeStep: CGFloat = 26
    /// Safety net for absurdly small visible frames; on real screens the
    /// small cap below is what sizes pins.
    public static let maxFraction: CGFloat = 0.8
    /// A pin opens no larger than this on its longest side — a small
    /// reference in the corner, not a second copy of the screen.
    public static let maxInitialDimension: CGFloat = 320
    /// Gap between a pin and the visible frame's top-right corner.
    public static let cornerMargin: CGFloat = 12

    public static func initialFrame(
        imagePointSize: CGSize, visibleFrame: CGRect, index: Int
    ) -> CGRect {
        let size = fittedSize(imagePointSize: imagePointSize, visibleFrame: visibleFrame)
        // Top-right corner (bottom-left origin: top = maxY), cascading
        // down-left so every pin's corner stays visible.
        let corner = CGPoint(
            x: visibleFrame.maxX - cornerMargin - size.width - CGFloat(index) * cascadeStep,
            y: visibleFrame.maxY - cornerMargin - size.height - CGFloat(index) * cascadeStep
        )
        return CGRect(
            origin: clampedOrigin(corner, size: size, visibleFrame: visibleFrame),
            size: size
        )
    }

    /// Point size, uniformly downscaled (never up) so the longest side fits
    /// `maxInitialDimension` — and, as a guard, within `maxFraction` of the
    /// visible frame.
    public static func fittedSize(
        imagePointSize: CGSize, visibleFrame: CGRect
    ) -> CGSize {
        guard imagePointSize.width > 0, imagePointSize.height > 0 else { return imagePointSize }
        let scale = min(
            1,
            maxInitialDimension / max(imagePointSize.width, imagePointSize.height),
            visibleFrame.width * maxFraction / imagePointSize.width,
            visibleFrame.height * maxFraction / imagePointSize.height
        )
        return CGSize(
            width: (imagePointSize.width * scale).rounded(),
            height: (imagePointSize.height * scale).rounded()
        )
    }

    /// Keeps a pin fully inside the visible frame; an oversized pin hugs
    /// the frame's origin edge.
    public static func clampedOrigin(
        _ origin: CGPoint, size: CGSize, visibleFrame: CGRect
    ) -> CGPoint {
        CGPoint(
            x: min(max(origin.x, visibleFrame.minX),
                   max(visibleFrame.maxX - size.width, visibleFrame.minX)),
            y: min(max(origin.y, visibleFrame.minY),
                   max(visibleFrame.maxY - size.height, visibleFrame.minY))
        )
    }
}
