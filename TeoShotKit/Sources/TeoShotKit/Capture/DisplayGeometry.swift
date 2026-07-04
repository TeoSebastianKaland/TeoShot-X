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

    /// CG-global rect (top-left origin, as the window server reports
    /// window frames) → local rect on a display whose CG bounds are given.
    /// Same orientation on both sides, so it's a pure translation.
    public static func topLeftLocalRect(
        fromCGGlobal rect: CGRect, displayBoundsCG: CGRect
    ) -> CGRect {
        rect.offsetBy(dx: -displayBoundsCG.minX, dy: -displayBoundsCG.minY)
    }

    /// AppKit-global point (bottom-left origin) → CG-global point (top-left
    /// origin). The two spaces share the primary display's top edge.
    public static func cgGlobalPoint(
        fromAppKitGlobal point: CGPoint, primaryDisplayHeight: CGFloat
    ) -> CGPoint {
        CGPoint(x: point.x, y: primaryDisplayHeight - point.y)
    }
}
