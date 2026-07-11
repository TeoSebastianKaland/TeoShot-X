import CoreGraphics
import Foundation

/// Which endpoint of a line/arrow a drag is editing.
public enum LineEndpoint: Sendable {
    case start
    case end
}

/// Handle positions for frame-based resizing.
public enum ResizeHandle: String, CaseIterable, Sendable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight

    public func position(in frame: CGRect) -> CGPoint {
        switch self {
        case .topLeft: CGPoint(x: frame.minX, y: frame.minY)
        case .top: CGPoint(x: frame.midX, y: frame.minY)
        case .topRight: CGPoint(x: frame.maxX, y: frame.minY)
        case .left: CGPoint(x: frame.minX, y: frame.midY)
        case .right: CGPoint(x: frame.maxX, y: frame.midY)
        case .bottomLeft: CGPoint(x: frame.minX, y: frame.maxY)
        case .bottom: CGPoint(x: frame.midX, y: frame.maxY)
        case .bottomRight: CGPoint(x: frame.maxX, y: frame.maxY)
        }
    }

    /// The frame after dragging this handle to `point`. Corners move both
    /// edges, sides move one; the result is standardized so dragging a
    /// corner across the shape flips cleanly.
    public static func frame(
        byMoving handle: ResizeHandle, of frame: CGRect, to point: CGPoint
    ) -> CGRect {
        var minX = frame.minX, minY = frame.minY
        var maxX = frame.maxX, maxY = frame.maxY
        switch handle {
        case .topLeft: minX = point.x; minY = point.y
        case .top: minY = point.y
        case .topRight: maxX = point.x; minY = point.y
        case .left: minX = point.x
        case .right: maxX = point.x
        case .bottomLeft: minX = point.x; maxY = point.y
        case .bottom: maxY = point.y
        case .bottomRight: maxX = point.x; maxY = point.y
        }
        return CGRect(
            x: min(minX, maxX), y: min(minY, maxY),
            width: abs(maxX - minX), height: abs(maxY - minY)
        )
    }
}

/// Pure edit geometry: what selection chrome should wrap, and how moves
/// and resizes rewrite an annotation. The canvas never does its own math.
public enum AnnotationGeometry {
    /// Visual extent, padded by stroke, for selection chrome and hit areas.
    public static func boundingRect(of annotation: Annotation) -> CGRect {
        switch annotation {
        case .arrow(let a):
            span(a.start, a.end).insetBy(dx: -a.lineWidth * 2, dy: -a.lineWidth * 2)
        case .line(let a):
            span(a.start, a.end).insetBy(dx: -a.lineWidth / 2, dy: -a.lineWidth / 2)
        case .rectangle(let a):
            a.rect.insetBy(dx: -a.lineWidth / 2, dy: -a.lineWidth / 2)
        case .ellipse(let a):
            a.rect.insetBy(dx: -a.lineWidth / 2, dy: -a.lineWidth / 2)
        case .freehand(let a):
            pointsBounds(a.points).insetBy(dx: -a.lineWidth / 2, dy: -a.lineWidth / 2)
        case .highlighter(let a):
            if let bars = a.snappedRects, !bars.isEmpty {
                rectsUnion(bars)
            } else {
                pointsBounds(a.points).insetBy(dx: -a.lineWidth / 2, dy: -a.lineWidth / 2)
            }
        case .text(let a):
            AnnotationRenderer.bounds(of: a)
        case .counter(let a):
            CGRect(
                x: a.center.x - a.diameter / 2, y: a.center.y - a.diameter / 2,
                width: a.diameter, height: a.diameter
            )
        case .blur(let a):
            a.rect
        case .pixelate(let a):
            a.rect
        }
    }

    /// The frame handle-based resizing edits, nil for kinds that resize by
    /// endpoint (line/arrow) or don't resize (text, counter).
    public static func resizableFrame(of annotation: Annotation) -> CGRect? {
        switch annotation {
        case .rectangle(let a): a.rect
        case .ellipse(let a): a.rect
        case .blur(let a): a.rect
        case .pixelate(let a): a.rect
        case .freehand(let a): pointsBounds(a.points)
        case .highlighter(let a):
            if let bars = a.snappedRects, !bars.isEmpty {
                rectsUnion(bars)
            } else {
                pointsBounds(a.points)
            }
        case .arrow, .line, .text, .counter: nil
        }
    }

    public static func endpoints(of annotation: Annotation) -> (start: CGPoint, end: CGPoint)? {
        switch annotation {
        case .arrow(let a): (a.start, a.end)
        case .line(let a): (a.start, a.end)
        default: nil
        }
    }

    // MARK: Transforms

    public static func translated(_ annotation: Annotation, by delta: CGSize) -> Annotation {
        func shift(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + delta.width, y: p.y + delta.height) }
        func shift(_ r: CGRect) -> CGRect { r.offsetBy(dx: delta.width, dy: delta.height) }
        switch annotation {
        case .arrow(var a):
            a.start = shift(a.start); a.end = shift(a.end); return .arrow(a)
        case .line(var a):
            a.start = shift(a.start); a.end = shift(a.end); return .line(a)
        case .rectangle(var a):
            a.rect = shift(a.rect); return .rectangle(a)
        case .ellipse(var a):
            a.rect = shift(a.rect); return .ellipse(a)
        case .freehand(var a):
            a.points = a.points.map(shift); return .freehand(a)
        case .highlighter(var a):
            a.points = a.points.map(shift)
            a.snappedRects = a.snappedRects?.map(shift)
            return .highlighter(a)
        case .text(var a):
            a.origin = shift(a.origin); return .text(a)
        case .counter(var a):
            a.center = shift(a.center); return .counter(a)
        case .blur(var a):
            a.rect = shift(a.rect); return .blur(a)
        case .pixelate(var a):
            a.rect = shift(a.rect); return .pixelate(a)
        }
    }

    /// Rewrites the annotation to occupy `newFrame`. Freehand/highlighter
    /// points scale proportionally into it.
    public static func withResizableFrame(_ annotation: Annotation, _ newFrame: CGRect) -> Annotation {
        switch annotation {
        case .rectangle(var a): a.rect = newFrame; return .rectangle(a)
        case .ellipse(var a): a.rect = newFrame; return .ellipse(a)
        case .blur(var a): a.rect = newFrame; return .blur(a)
        case .pixelate(var a): a.rect = newFrame; return .pixelate(a)
        case .freehand(var a):
            a.points = scaled(a.points, into: newFrame); return .freehand(a)
        case .highlighter(var a):
            if let bars = a.snappedRects, !bars.isEmpty {
                // Bars and points scale off the SAME basis (the bars' union,
                // which is what resizableFrame hands the handles) so the
                // hidden stroke stays registered with the visible bars.
                let basis = rectsUnion(bars)
                a.snappedRects = bars.map { mapped($0, from: basis, into: newFrame) }
                a.points = a.points.map { mapped($0, from: basis, into: newFrame) }
            } else {
                a.points = scaled(a.points, into: newFrame)
            }
            return .highlighter(a)
        case .arrow, .line, .text, .counter:
            return annotation
        }
    }

    public static func withEndpoint(
        _ annotation: Annotation, _ endpoint: LineEndpoint, at point: CGPoint
    ) -> Annotation {
        switch (annotation, endpoint) {
        case (.arrow(var a), .start): a.start = point; return .arrow(a)
        case (.arrow(var a), .end): a.end = point; return .arrow(a)
        case (.line(var a), .start): a.start = point; return .line(a)
        case (.line(var a), .end): a.end = point; return .line(a)
        default: return annotation
        }
    }

    // MARK: Internals

    private static func span(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x), y: min(a.y, b.y),
            width: abs(a.x - b.x), height: abs(a.y - b.y)
        )
    }

    private static func pointsBounds(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); minY = min(minY, p.y)
            maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func rectsUnion(_ rects: [CGRect]) -> CGRect {
        rects.dropFirst().reduce(rects.first ?? .zero) { $0.union($1) }
    }

    /// Affine map of `basis` onto `frame`, applied to a point/rect. A
    /// degenerate basis axis collapses to the frame's leading edge.
    private static func mapped(_ p: CGPoint, from basis: CGRect, into frame: CGRect) -> CGPoint {
        CGPoint(
            x: basis.width > 0
                ? frame.minX + (p.x - basis.minX) * frame.width / basis.width : frame.minX,
            y: basis.height > 0
                ? frame.minY + (p.y - basis.minY) * frame.height / basis.height : frame.minY
        )
    }

    private static func mapped(_ r: CGRect, from basis: CGRect, into frame: CGRect) -> CGRect {
        let origin = mapped(r.origin, from: basis, into: frame)
        return CGRect(
            x: origin.x, y: origin.y,
            width: basis.width > 0 ? r.width * frame.width / basis.width : 0,
            height: basis.height > 0 ? r.height * frame.height / basis.height : 0
        )
    }

    private static func scaled(_ points: [CGPoint], into frame: CGRect) -> [CGPoint] {
        let bounds = pointsBounds(points)
        let sx = bounds.width > 0 ? frame.width / bounds.width : 0
        let sy = bounds.height > 0 ? frame.height / bounds.height : 0
        return points.map { p in
            CGPoint(
                x: bounds.width > 0 ? frame.minX + (p.x - bounds.minX) * sx : frame.midX,
                y: bounds.height > 0 ? frame.minY + (p.y - bounds.minY) * sy : frame.midY
            )
        }
    }
}
