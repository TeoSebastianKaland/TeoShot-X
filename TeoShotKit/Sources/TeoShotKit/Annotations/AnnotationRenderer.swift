import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation

/// Draws the annotation stack. The editor canvas and the export path both
/// go through `draw(_:in:)`, so on-screen and flattened output are pixel-
/// for-pixel the same rendering code.
public enum AnnotationRenderer {
    /// Flattens the document (original + annotations, honoring crop) into
    /// a new bitmap at the document's pixel scale. The original is only
    /// ever a draw SOURCE — never a render target.
    public static func render(_ document: AnnotationDocument) -> CGImage? {
        let scale = document.scale
        let pointSize = document.pointSize
        let visible = document.cropRect ?? CGRect(origin: .zero, size: pointSize)
        let widthPx = Int((visible.width * scale).rounded())
        let heightPx = Int((visible.height * scale).rounded())
        guard widthPx > 0, heightPx > 0, let context = CGContext(
            data: nil,
            width: widthPx,
            height: heightPx,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: document.original.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        // Enter top-left document point space.
        context.translateBy(x: 0, y: CGFloat(heightPx))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -visible.minX, y: -visible.minY)

        // CGContext.draw is y-up; un-flip just for the bitmap.
        context.saveGState()
        context.translateBy(x: 0, y: pointSize.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(document.original, in: CGRect(origin: .zero, size: pointSize))
        context.restoreGState()

        // Layers in order. Redactions snapshot the bitmap composed SO FAR
        // (original + everything below them), so they are re-applied from
        // clean pixels every render — non-destructive and order-aware.
        for annotation in document.annotations {
            switch annotation {
            case .blur(let blur):
                applyRedaction(
                    in: context, region: blur.rect, visible: visible, scale: scale
                ) { patch in
                    patch.clampedToExtent()
                        .applyingGaussianBlur(sigma: blur.radius * scale)
                        .cropped(to: patch.extent)
                }
            case .pixelate(let pixelate):
                applyRedaction(
                    in: context, region: pixelate.rect, visible: visible, scale: scale
                ) { patch in
                    let filter = CIFilter.pixellate()
                    filter.inputImage = patch.clampedToExtent()
                    filter.scale = Float(max(pixelate.blockSize * scale, 1))
                    filter.center = .zero
                    return (filter.outputImage ?? patch).cropped(to: patch.extent)
                }
            default:
                draw([annotation], in: context)
            }
        }
        return context.makeImage()
    }

    private static let ciContext = CIContext()

    /// Snapshots the composed bitmap, filters the region, and draws the
    /// result back clipped to the region. Only callable in the bitmap
    /// render path — which is the only path, since the editor canvas
    /// displays render() output directly.
    private static func applyRedaction(
        in context: CGContext,
        region: CGRect,
        visible: CGRect,
        scale: CGFloat,
        filter: (CIImage) -> CIImage
    ) {
        guard let snapshot = context.makeImage() else { return }
        let pixelRegion = CGRect(
            x: (region.minX - visible.minX) * scale,
            y: (region.minY - visible.minY) * scale,
            width: region.width * scale,
            height: region.height * scale
        ).integral.intersection(
            CGRect(x: 0, y: 0, width: snapshot.width, height: snapshot.height)
        )
        guard !pixelRegion.isEmpty,
              let patch = snapshot.cropping(to: pixelRegion) else { return }

        let filtered = filter(CIImage(cgImage: patch))
        guard let output = ciContext.createCGImage(
            filtered, from: CGRect(x: 0, y: 0, width: patch.width, height: patch.height)
        ) else { return }

        // Back into flipped doc-point space; clip so edge rounding can't bleed.
        let regionPoints = CGRect(
            x: pixelRegion.minX / scale + visible.minX,
            y: pixelRegion.minY / scale + visible.minY,
            width: pixelRegion.width / scale,
            height: pixelRegion.height / scale
        )
        context.saveGState()
        context.clip(to: regionPoints)
        context.translateBy(x: regionPoints.minX, y: regionPoints.minY + regionPoints.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(output, in: CGRect(origin: .zero, size: regionPoints.size))
        context.restoreGState()
    }

    /// Draws non-redaction annotations into a context whose space is
    /// top-left-origin document points. Redactions need the composed
    /// bitmap to sample and are handled inside render().
    public static func draw(_ annotations: [Annotation], in context: CGContext) {
        for annotation in annotations {
            context.saveGState()
            switch annotation {
            case .arrow(let arrow): draw(arrow, in: context)
            case .line(let line): draw(line, in: context)
            case .rectangle(let rectangle): draw(rectangle, in: context)
            case .ellipse(let ellipse): draw(ellipse, in: context)
            case .freehand(let freehand): draw(freehand, in: context)
            case .highlighter(let highlighter): draw(highlighter, in: context)
            case .text(let text): draw(text, in: context)
            case .counter(let counter): draw(counter, in: context)
            case .blur, .pixelate:
                break // handled by render(), which owns the bitmap.
            }
            context.restoreGState()
        }
    }

    // MARK: Shapes

    private static func draw(_ line: LineAnnotation, in context: CGContext) {
        context.setStrokeColor(line.color.cgColor)
        context.setLineWidth(line.lineWidth)
        context.setLineCap(.round)
        context.move(to: line.start)
        context.addLine(to: line.end)
        context.strokePath()
    }

    private static func draw(_ arrow: ArrowAnnotation, in context: CGContext) {
        let vector = CGPoint(x: arrow.end.x - arrow.start.x, y: arrow.end.y - arrow.start.y)
        let length = max(hypot(vector.x, vector.y), 0.001)
        let direction = CGPoint(x: vector.x / length, y: vector.y / length)
        let headLength = min(max(arrow.lineWidth * 3.2, 12), length)
        let headWidth = headLength * 0.9

        // Shaft stops where the head begins so the tip stays sharp.
        let shaftEnd = CGPoint(
            x: arrow.end.x - direction.x * headLength,
            y: arrow.end.y - direction.y * headLength
        )
        context.setStrokeColor(arrow.color.cgColor)
        context.setLineWidth(arrow.lineWidth)
        context.setLineCap(.round)
        context.move(to: arrow.start)
        context.addLine(to: shaftEnd)
        context.strokePath()

        let normal = CGPoint(x: -direction.y, y: direction.x)
        let base = shaftEnd
        context.setFillColor(arrow.color.cgColor)
        context.move(to: arrow.end)
        context.addLine(to: CGPoint(
            x: base.x + normal.x * headWidth / 2, y: base.y + normal.y * headWidth / 2
        ))
        context.addLine(to: CGPoint(
            x: base.x - normal.x * headWidth / 2, y: base.y - normal.y * headWidth / 2
        ))
        context.closePath()
        context.fillPath()
    }

    private static func draw(_ rectangle: RectangleAnnotation, in context: CGContext) {
        if let fill = rectangle.fill {
            context.setFillColor(fill.cgColor)
            context.fill(rectangle.rect)
        }
        context.setStrokeColor(rectangle.color.cgColor)
        context.setLineWidth(rectangle.lineWidth)
        context.stroke(rectangle.rect)
    }

    private static func draw(_ ellipse: EllipseAnnotation, in context: CGContext) {
        if let fill = ellipse.fill {
            context.setFillColor(fill.cgColor)
            context.fillEllipse(in: ellipse.rect)
        }
        context.setStrokeColor(ellipse.color.cgColor)
        context.setLineWidth(ellipse.lineWidth)
        context.strokeEllipse(in: ellipse.rect)
    }

    private static func draw(_ freehand: FreehandAnnotation, in context: CGContext) {
        strokePolyline(
            freehand.points, color: freehand.color, lineWidth: freehand.lineWidth,
            in: context
        )
    }

    private static func draw(_ highlighter: HighlighterAnnotation, in context: CGContext) {
        context.setBlendMode(.multiply)
        if let bars = highlighter.snappedRects, !bars.isEmpty {
            // Word-snapped: one filled bar per crossed text line, in place
            // of the stroke (the stroke is kept as the underlying gesture).
            context.setFillColor(highlighter.color.cgColor)
            for bar in bars where !bar.isEmpty {
                let radius = min(3, bar.width / 2, bar.height / 2)
                context.addPath(CGPath(
                    roundedRect: bar, cornerWidth: radius, cornerHeight: radius,
                    transform: nil
                ))
            }
            context.fillPath()
        } else {
            strokePolyline(
                highlighter.points, color: highlighter.color, lineWidth: highlighter.lineWidth,
                in: context
            )
        }
    }

    private static func strokePolyline(
        _ points: [CGPoint], color: AnnotationColor, lineWidth: CGFloat,
        in context: CGContext
    ) {
        guard let first = points.first else { return }
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: first)
        if points.count == 1 {
            context.addLine(to: first) // a tap still leaves a dot
        }
        for point in points.dropFirst() {
            context.addLine(to: point)
        }
        context.strokePath()
    }

    // MARK: Text

    private static func draw(_ text: TextAnnotation, in context: CGContext) {
        let font = CTFontCreateUIFontForLanguage(.system, text.fontSize, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, text.fontSize, nil)
        let line = ctLine(text.text, font: font, color: text.color)
        let ascent = CTFontGetAscent(font)

        context.translateBy(x: text.origin.x, y: text.origin.y + ascent)
        context.scaleBy(x: 1, y: -1) // CoreText draws y-up
        context.textPosition = .zero
        CTLineDraw(line, context)
    }

    private static func draw(_ counter: CounterAnnotation, in context: CGContext) {
        let radius = counter.diameter / 2
        let circle = CGRect(
            x: counter.center.x - radius, y: counter.center.y - radius,
            width: counter.diameter, height: counter.diameter
        )
        context.setFillColor(counter.color.cgColor)
        context.fillEllipse(in: circle)

        let fontSize = counter.diameter * 0.55
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let line = ctLine("\(counter.number)", font: font, color: .white)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

        context.translateBy(
            x: counter.center.x - bounds.width / 2 - bounds.minX,
            y: counter.center.y + (CTFontGetAscent(font) - CTFontGetDescent(font)) / 2
        )
        context.scaleBy(x: 1, y: -1)
        context.textPosition = .zero
        CTLineDraw(line, context)
    }

    /// Measured extent of a text annotation in document points — used by
    /// hit-testing and selection chrome so they match what gets drawn.
    public static func bounds(of text: TextAnnotation) -> CGRect {
        let font = CTFontCreateUIFontForLanguage(.system, text.fontSize, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, text.fontSize, nil)
        let line = ctLine(text.text.isEmpty ? " " : text.text, font: font, color: text.color)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return CGRect(
            x: text.origin.x, y: text.origin.y,
            width: max(width, 4), height: ascent + descent + leading
        )
    }

    private static func ctLine(_ string: String, font: CTFont, color: AnnotationColor) -> CTLine {
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color.cgColor,
        ]
        let attributed = CFAttributedStringCreate(
            nil, string as CFString, attributes as CFDictionary
        )!
        return CTLineCreateWithAttributedString(attributed)
    }
}
