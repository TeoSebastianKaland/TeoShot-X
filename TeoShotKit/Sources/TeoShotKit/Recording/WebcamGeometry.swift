import CoreGraphics
import Foundation

/// Bubble outline for the on-screen webcam overlay.
public enum WebcamShape: String, Codable, CaseIterable, Sendable {
    case circle
    case roundedRectangle
}

/// The three bubble sizes; point dimensions depend on the shape (circles
/// are square, rectangles 16:9).
public enum WebcamSize: String, Codable, CaseIterable, Sendable {
    case small
    case medium
    case large
}

/// Pure layout math for the webcam bubble panel: shape/size → dimensions,
/// default corner placement, and keeping a dragged bubble on screen.
public enum WebcamGeometry {
    public static func dimensions(shape: WebcamShape, size: WebcamSize) -> CGSize {
        switch (shape, size) {
        case (.circle, .small): return CGSize(width: 140, height: 140)
        case (.circle, .medium): return CGSize(width: 190, height: 190)
        case (.circle, .large): return CGSize(width: 260, height: 260)
        case (.roundedRectangle, .small): return CGSize(width: 240, height: 135)
        case (.roundedRectangle, .medium): return CGSize(width: 320, height: 180)
        case (.roundedRectangle, .large): return CGSize(width: 426, height: 240)
        }
    }

    /// Bottom-right corner with a margin — the Quick Access stack owns the
    /// bottom-left, so the bubble takes the opposite corner by default.
    public static func defaultOrigin(size: CGSize, visibleFrame: CGRect) -> CGPoint {
        CGPoint(
            x: visibleFrame.maxX - size.width - margin,
            y: visibleFrame.minY + margin
        )
    }

    /// Keeps the bubble fully inside the visible frame; a bubble larger
    /// than the frame pins to the frame's origin edge.
    public static func clampedOrigin(
        _ origin: CGPoint, size: CGSize, visibleFrame: CGRect
    ) -> CGPoint {
        CGPoint(
            x: min(max(origin.x, visibleFrame.minX), max(visibleFrame.maxX - size.width, visibleFrame.minX)),
            y: min(max(origin.y, visibleFrame.minY), max(visibleFrame.maxY - size.height, visibleFrame.minY))
        )
    }

    static let margin: CGFloat = 24
}
