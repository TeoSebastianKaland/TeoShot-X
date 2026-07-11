import CoreGraphics
import Foundation

/// Pure word-snap geometry for the highlighter: which recognized words a
/// stroke crossed, merged into one bar per text line. No Vision here — the
/// caller supplies TextRecognizer output — so every rule is unit-testable
/// with synthetic lines.
public enum WordSnap {
    /// Extra reach around each highlight bar beyond the line box.
    public static let padding: CGFloat = 2

    /// Highlight bars in DOCUMENT POINTS for a stroke drawn over recognized
    /// text. `lines` are TextRecognizer output (image-space PIXELS, top-left
    /// origin); `scale` is the document's pixels-per-point and converts them.
    /// A word is included iff the stroke polyline, inflated by half its
    /// width, intersects the word box. Per line, included words merge into
    /// one first-to-last run at the line's height. Empty when the stroke
    /// touches no word.
    public static func snapRects(
        stroke: [CGPoint],
        strokeWidth: CGFloat,
        lines: [RecognizedLine],
        scale: CGFloat
    ) -> [CGRect] {
        guard !stroke.isEmpty, scale > 0 else { return [] }
        let reach = max(strokeWidth / 2, 0)

        var runs: [CGRect] = []
        for line in lines {
            let hit = line.words
                .map { toPoints($0.boundingBox, scale: scale) }
                .filter { strokeIntersects(stroke, $0.insetBy(dx: -reach, dy: -reach)) }
            guard let first = hit.first else { continue }

            // One continuous bar per line — first to last crossed word,
            // at the LINE box's height so runs on a line align.
            var minX = first.minX
            var maxX = first.maxX
            for box in hit.dropFirst() {
                minX = min(minX, box.minX)
                maxX = max(maxX, box.maxX)
            }
            let lineBox = toPoints(line.boundingBox, scale: scale)
            runs.append(CGRect(
                x: minX - padding,
                y: lineBox.minY - padding,
                width: maxX - minX + padding * 2,
                height: lineBox.height + padding * 2
            ))
        }
        return runs
    }

    /// TextRecognizer boxes are image-space pixels; the annotation document
    /// is points (pixels / scale). Skipping this divide lands every snap at
    /// double offset/size on retina.
    private static func toPoints(_ pixelRect: CGRect, scale: CGFloat) -> CGRect {
        pixelRect.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
    }

    // MARK: Stroke ∩ rect

    private static func strokeIntersects(_ stroke: [CGPoint], _ rect: CGRect) -> Bool {
        guard let first = stroke.first else { return false }
        guard stroke.count > 1 else { return rect.contains(first) }
        for index in 0..<(stroke.count - 1)
        where segmentIntersects(stroke[index], stroke[index + 1], rect) {
            return true
        }
        return false
    }

    /// Liang–Barsky segment/rect clip test.
    private static func segmentIntersects(_ a: CGPoint, _ b: CGPoint, _ rect: CGRect) -> Bool {
        let dx = b.x - a.x
        let dy = b.y - a.y
        var tMin: CGFloat = 0
        var tMax: CGFloat = 1
        let clips: [(p: CGFloat, q: CGFloat)] = [
            (-dx, a.x - rect.minX), // left
            (dx, rect.maxX - a.x), // right
            (-dy, a.y - rect.minY), // top
            (dy, rect.maxY - a.y), // bottom
        ]
        for (p, q) in clips {
            if p == 0 {
                if q < 0 { return false } // parallel and outside this edge
            } else {
                let t = q / p
                if p < 0 {
                    tMin = max(tMin, t)
                } else {
                    tMax = min(tMax, t)
                }
                if tMin > tMax { return false }
            }
        }
        return true
    }
}
