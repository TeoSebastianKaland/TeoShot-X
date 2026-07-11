import CoreGraphics
import Foundation

/// Selection hit-testing in document point space. Pure so the canvas
/// carries no geometry logic of its own.
public enum AnnotationHitTester {
    /// Topmost (last-drawn) annotation whose visual shape contains the
    /// point, within tolerance.
    public static func annotation(
        at point: CGPoint, in annotations: [Annotation], tolerance: CGFloat = 6
    ) -> Annotation? {
        annotations.reversed().first { hits($0, at: point, tolerance: tolerance) }
    }

    static func hits(_ annotation: Annotation, at point: CGPoint, tolerance: CGFloat) -> Bool {
        switch annotation {
        case .arrow(let a):
            return distance(point, toSegment: a.start, a.end)
                <= max(a.lineWidth * 2, tolerance)
        case .line(let a):
            return distance(point, toSegment: a.start, a.end)
                <= max(a.lineWidth / 2, tolerance)
        case .rectangle(let a):
            return hitsRectShape(a.rect, fill: a.fill != nil, lineWidth: a.lineWidth,
                                 point: point, tolerance: tolerance)
        case .ellipse(let a):
            return hitsEllipse(a.rect, fill: a.fill != nil, lineWidth: a.lineWidth,
                               point: point, tolerance: tolerance)
        case .freehand(let a):
            return hitsPolyline(a.points, lineWidth: a.lineWidth, point: point, tolerance: tolerance)
        case .highlighter(let a):
            if let bars = a.snappedRects, !bars.isEmpty {
                return bars.contains {
                    $0.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
                }
            }
            return hitsPolyline(a.points, lineWidth: a.lineWidth, point: point, tolerance: tolerance)
        case .text(let a):
            return AnnotationRenderer.bounds(of: a)
                .insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .counter(let a):
            return hypot(point.x - a.center.x, point.y - a.center.y)
                <= a.diameter / 2 + tolerance
        case .blur(let a):
            return a.rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .pixelate(let a):
            return a.rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    // MARK: Shape math

    static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let ab = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let lengthSquared = ab.x * ab.x + ab.y * ab.y
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / lengthSquared))
        let closest = CGPoint(x: a.x + ab.x * t, y: a.y + ab.y * t)
        return hypot(p.x - closest.x, p.y - closest.y)
    }

    private static func hitsRectShape(
        _ rect: CGRect, fill: Bool, lineWidth: CGFloat, point: CGPoint, tolerance: CGFloat
    ) -> Bool {
        let pad = max(lineWidth / 2, tolerance)
        let outer = rect.insetBy(dx: -pad, dy: -pad)
        if fill { return outer.contains(point) }
        let inner = rect.insetBy(dx: pad, dy: pad)
        return outer.contains(point) && !(inner.width > 0 && inner.height > 0 && inner.contains(point))
    }

    private static func hitsEllipse(
        _ rect: CGRect, fill: Bool, lineWidth: CGFloat, point: CGPoint, tolerance: CGFloat
    ) -> Bool {
        let rx = rect.width / 2, ry = rect.height / 2
        guard rx > 0, ry > 0 else { return false }
        let dx = (point.x - rect.midX) / rx
        let dy = (point.y - rect.midY) / ry
        let radial = hypot(dx, dy)
        // Convert the tolerance band into normalized units via the smaller radius.
        let band = max(lineWidth / 2, tolerance) / min(rx, ry)
        if fill { return radial <= 1 + band }
        return abs(radial - 1) <= band
    }

    private static func hitsPolyline(
        _ points: [CGPoint], lineWidth: CGFloat, point: CGPoint, tolerance: CGFloat
    ) -> Bool {
        let reach = max(lineWidth / 2, tolerance)
        guard points.count > 1 else {
            guard let only = points.first else { return false }
            return hypot(point.x - only.x, point.y - only.y) <= reach
        }
        for index in 0..<(points.count - 1)
        where distance(point, toSegment: points[index], points[index + 1]) <= reach {
            return true
        }
        return false
    }
}
