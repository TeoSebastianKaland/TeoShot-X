import CoreGraphics
import Foundation

/// Placement math for pinned captures: point-size window centered on the
/// visible frame, scaled down when the capture is larger than the screen
/// comfortably fits, cascaded so consecutive pins don't stack invisibly.
public enum PinGeometry {
    /// Successive pins step down-right by this much.
    public static let cascadeStep: CGFloat = 26
    /// A pin never exceeds this fraction of the visible frame.
    public static let maxFraction: CGFloat = 0.8

    public static func initialFrame(
        imagePointSize: CGSize, visibleFrame: CGRect, index: Int
    ) -> CGRect {
        let size = fittedSize(imagePointSize: imagePointSize, visibleFrame: visibleFrame)
        let centered = CGPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.midY - size.height / 2
        )
        let cascaded = CGPoint(
            x: centered.x + CGFloat(index) * cascadeStep,
            y: centered.y - CGFloat(index) * cascadeStep
        )
        return CGRect(
            origin: clampedOrigin(cascaded, size: size, visibleFrame: visibleFrame),
            size: size
        )
    }

    /// Point size, uniformly downscaled (never up) so both dimensions fit
    /// within `maxFraction` of the visible frame.
    public static func fittedSize(
        imagePointSize: CGSize, visibleFrame: CGRect
    ) -> CGSize {
        guard imagePointSize.width > 0, imagePointSize.height > 0 else { return imagePointSize }
        let scale = min(
            1,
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
