import CoreGraphics

/// Pure coordinate math for the selection UI. Two spaces are in play:
/// AppKit-global (origin bottom-left of the main display, y up) and
/// display-local "view" coordinates (origin top-left of one display, y
/// down) — the latter is also what SCStreamConfiguration.sourceRect wants.
public enum DisplayGeometry {
    /// Rect spanned by a drag between two points, from any direction.
    public static func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(a.x - b.x),
            height: abs(a.y - b.y)
        )
    }

    /// Constrains a selection to its display so an off-edge drag can't
    /// produce a sourceRect outside the captured content.
    public static func clamped(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        let intersection = rect.intersection(bounds)
        return intersection.isNull ? .zero : intersection
    }

    /// Rounds to whole points so pixel dimensions derived from the rect
    /// are stable (no half-pixel sampling at display edges).
    public static func wholePointRect(_ rect: CGRect) -> CGRect {
        let minX = rect.minX.rounded()
        let minY = rect.minY.rounded()
        return CGRect(
            x: minX,
            y: minY,
            width: (rect.maxX.rounded() - minX),
            height: (rect.maxY.rounded() - minY)
        )
    }

    /// Index of the display frame containing a global point. AppKit
    /// semantics: a frame owns its min edges; shared edges go to the
    /// first matching frame.
    public static func frameIndex(containing point: CGPoint, frames: [CGRect]) -> Int? {
        frames.firstIndex { frame in
            point.x >= frame.minX && point.x < frame.maxX
                && point.y >= frame.minY && point.y < frame.maxY
        }
    }

    /// AppKit-global point → display-local top-left-origin point.
    public static func topLeftLocalPoint(
        fromGlobal point: CGPoint, screenFrame: CGRect
    ) -> CGPoint {
        CGPoint(x: point.x - screenFrame.minX, y: screenFrame.maxY - point.y)
    }
}
