import CoreGraphics
import Foundation
import Testing
@testable import TeoShotKit

// Synthetic recognizer output — all boxes in image-space PIXELS, top-left
// origin, exactly what TextRecognizer emits. No Vision anywhere in here.
private func word(_ text: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> RecognizedWord {
    RecognizedWord(text: text, boundingBox: CGRect(x: x, y: y, width: w, height: h))
}

/// One line: "alpha beta gamma" at y 10–30px, words at x 10–50, 60–100, 110–150.
private func sampleLine(y: CGFloat = 10) -> RecognizedLine {
    RecognizedLine(
        text: "alpha beta gamma",
        boundingBox: CGRect(x: 10, y: y, width: 140, height: 20),
        words: [
            word("alpha", 10, y + 2, 40, 16),
            word("beta", 60, y + 2, 40, 16),
            word("gamma", 110, y + 2, 40, 16),
        ]
    )
}

struct WordSnapTests {
    // MARK: Inclusion rule

    @Test func strokeAcrossTwoWordsSnapsToTheirRun() {
        // Stroke crosses alpha and beta; gamma (inflated to x≥101 by the
        // 9pt reach) stays clear of the stroke's end at x=80.
        let runs = WordSnap.snapRects(
            stroke: [CGPoint(x: 5, y: 20), CGPoint(x: 80, y: 20)],
            strokeWidth: 18,
            lines: [sampleLine()],
            scale: 1
        )
        #expect(runs == [CGRect(x: 8, y: 8, width: 94, height: 24)])
    }

    @Test func strokeTouchingNothingSnapsToNothing() {
        let runs = WordSnap.snapRects(
            stroke: [CGPoint(x: 5, y: 200), CGPoint(x: 80, y: 200)],
            strokeWidth: 18,
            lines: [sampleLine()],
            scale: 1
        )
        #expect(runs.isEmpty)
    }

    @Test func anyIntersectionIncludesAGrazedWord() {
        // Horizontal stroke at y=32, below alpha's box (maxY 28). A wide
        // marker (reach 9) grazes it; a thin one (reach 1) misses.
        let stroke = [CGPoint(x: 10, y: 32), CGPoint(x: 50, y: 32)]
        let wide = WordSnap.snapRects(
            stroke: stroke, strokeWidth: 18, lines: [sampleLine()], scale: 1
        )
        #expect(wide.count == 1)
        let thin = WordSnap.snapRects(
            stroke: stroke, strokeWidth: 2, lines: [sampleLine()], scale: 1
        )
        #expect(thin.isEmpty)
    }

    @Test func runSpansFirstToLastEvenAcrossASkippedWord() {
        // V-detour: hits alpha and gamma, arcs over beta. The bar must
        // still be one continuous first-to-last run — no holes mid-line.
        let runs = WordSnap.snapRects(
            stroke: [
                CGPoint(x: 20, y: 15), CGPoint(x: 40, y: 80),
                CGPoint(x: 100, y: 80), CGPoint(x: 115, y: 15),
            ],
            strokeWidth: 2,
            lines: [sampleLine()],
            scale: 1
        )
        #expect(runs.count == 1)
        // alpha.minX (10) to gamma.maxX (150), padded by 2.
        #expect(runs.first == CGRect(x: 8, y: 8, width: 144, height: 24))
    }

    @Test func multiLineStrokeYieldsOneBarPerLine() {
        let lines = [sampleLine(y: 10), sampleLine(y: 50)]
        let runs = WordSnap.snapRects(
            stroke: [CGPoint(x: 30, y: 20), CGPoint(x: 30, y: 60)],
            strokeWidth: 18,
            lines: lines,
            scale: 1
        )
        #expect(runs.count == 2)
        #expect(runs[0].minY < runs[1].minY)
    }

    @Test func singlePointTapSnapsToTheWordUnderIt() {
        let runs = WordSnap.snapRects(
            stroke: [CGPoint(x: 30, y: 20)],
            strokeWidth: 18,
            lines: [sampleLine()],
            scale: 1
        )
        // Only alpha: run is alpha's own box, padded.
        #expect(runs == [CGRect(x: 8, y: 8, width: 44, height: 24)])
    }

    // MARK: Pixels → points (the retina-critical divide)

    @Test func scaleTwoConvertsPixelBoxesToDocumentPoints() {
        // Same pixel boxes as sampleLine, but the document is retina:
        // every box halves. The stroke is given in DOCUMENT POINTS.
        let runs = WordSnap.snapRects(
            stroke: [CGPoint(x: 2, y: 10), CGPoint(x: 40, y: 10)],
            strokeWidth: 18,
            lines: [sampleLine()],
            scale: 2
        )
        // In points: alpha (5,6,20,8), beta (30,6,20,8), gamma (55,6,20,8).
        // The stroke (ends x=40, reach 9) hits alpha and beta; gamma's
        // inflated box starts at x=46 — clear. Run = alpha.minX 5 to
        // beta.maxX 50, line box (5,5,100,10), padded 2.
        #expect(runs == [CGRect(x: 3, y: 3, width: 49, height: 14)])
    }

    @Test func forgettingTheScaleDivideWouldDoubleTheSnap() {
        // The regression this slice must never ship: without the 1/scale
        // transform, the same tap at scale 2 would return the PIXEL-space
        // run (8,8,44,24) — double the correct point-space geometry.
        let runs = WordSnap.snapRects(
            stroke: [CGPoint(x: 15, y: 10)], strokeWidth: 18,
            lines: [sampleLine()], scale: 2
        )
        // alpha in points spans x 5–25; line box is (5,5,100,10); pad 2.
        #expect(runs == [CGRect(x: 3, y: 3, width: 24, height: 14)])
    }

    @Test func zeroLinesOrEmptyStrokeIsSafe() {
        #expect(WordSnap.snapRects(stroke: [], strokeWidth: 18, lines: [sampleLine()], scale: 1).isEmpty)
        #expect(WordSnap.snapRects(
            stroke: [CGPoint(x: 30, y: 20)], strokeWidth: 18, lines: [], scale: 1
        ).isEmpty)
    }
}

// MARK: - Model + machinery with snappedRects

struct SnappedHighlighterTests {
    private let bars = [
        CGRect(x: 8, y: 8, width: 94, height: 24),
        CGRect(x: 8, y: 48, width: 60, height: 24),
    ]

    private func snapped() -> HighlighterAnnotation {
        HighlighterAnnotation(
            points: [CGPoint(x: 5, y: 20), CGPoint(x: 80, y: 60)],
            snappedRects: bars
        )
    }

    @Test func snappedRectsRoundTripThroughJSON() throws {
        let annotation = Annotation.highlighter(snapped())
        let data = try JSONEncoder().encode(annotation)
        let decoded = try JSONDecoder().decode(Annotation.self, from: data)
        #expect(decoded == annotation)
    }

    @Test func preSnapJSONDecodesToNilRects() throws {
        // A freehand highlighter encodes WITHOUT the snappedRects key —
        // i.e. its JSON is what every pre-snap .teoshot contains — and
        // must decode back to nil (freehand), not fail or default.
        let old = Annotation.highlighter(HighlighterAnnotation(
            points: [CGPoint(x: 0, y: 5), CGPoint(x: 12, y: 5)]
        ))
        let data = try JSONEncoder().encode(old)
        #expect(!String(decoding: data, as: UTF8.self).contains("snappedRects"))

        guard case .highlighter(let decoded) = try JSONDecoder().decode(Annotation.self, from: data) else {
            Issue.record("wrong kind"); return
        }
        #expect(decoded.snappedRects == nil)
        #expect(.highlighter(decoded) == old)
    }

    @Test func translationMovesBarsWithThePoints() {
        let moved = AnnotationGeometry.translated(
            .highlighter(snapped()), by: CGSize(width: 10, height: -5)
        )
        guard case .highlighter(let m) = moved else { Issue.record("wrong kind"); return }
        #expect(m.snappedRects == bars.map { $0.offsetBy(dx: 10, dy: -5) })
        #expect(m.points.first == CGPoint(x: 15, y: 15))
    }

    @Test func resizeScalesBarsIntoTheNewFrame() throws {
        let annotation = Annotation.highlighter(snapped())
        let frame = try #require(AnnotationGeometry.resizableFrame(of: annotation))
        #expect(frame == CGRect(x: 8, y: 8, width: 94, height: 64)) // bars' union

        let doubled = CGRect(x: 8, y: 8, width: 188, height: 128)
        let resized = AnnotationGeometry.withResizableFrame(annotation, doubled)
        guard case .highlighter(let r) = resized else { Issue.record("wrong kind"); return }
        #expect(r.snappedRects?.first == CGRect(x: 8, y: 8, width: 188, height: 48))
        #expect(AnnotationGeometry.resizableFrame(of: resized) == doubled)
    }

    @Test func hitTestUsesBarsNotTheHiddenStroke() {
        let annotation = Annotation.highlighter(snapped())
        // Inside a bar → hit.
        #expect(AnnotationHitTester.hits(annotation, at: CGPoint(x: 50, y: 20), tolerance: 2))
        // On the hidden stroke's midpoint, outside every bar → miss
        // (the bars ARE the visual shape now).
        #expect(!AnnotationHitTester.hits(annotation, at: CGPoint(x: 42.5, y: 40), tolerance: 2))
    }

    @Test func snappedBarsRenderAsFilledBarsNotAStroke() throws {
        let base: CGImage = {
            let context = CGContext(
                data: nil, width: 200, height: 100,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
            return context.makeImage()!
        }()
        var document = AnnotationDocument(original: base, scale: 1)
        document.add(.highlighter(HighlighterAnnotation(
            points: [CGPoint(x: 5, y: 90), CGPoint(x: 190, y: 90)], // decoy stroke, far from bars
            snappedRects: [CGRect(x: 20, y: 20, width: 100, height: 20)]
        )))
        let rendered = try #require(AnnotationRenderer.render(document))

        func rgba(_ x: Int, _ y: Int) -> [UInt8] {
            let context = CGContext(
                data: nil, width: 1, height: 1,
                bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(rendered, in: CGRect(
                x: -CGFloat(x), y: -CGFloat(rendered.height - 1 - y),
                width: CGFloat(rendered.width), height: CGFloat(rendered.height)
            ))
            let data = context.data!.bindMemory(to: UInt8.self, capacity: 4)
            return [data[0], data[1], data[2], data[3]]
        }

        // Inside the bar: white × marker yellow = yellow tint.
        let tinted = rgba(70, 30)
        #expect(tinted[0] > 200 && tinted[1] > 170 && tinted[2] < 120)
        // On the stroke path: NOT drawn when bars are present.
        let strokePath = rgba(100, 90)
        #expect(strokePath[0] > 240 && strokePath[1] > 240 && strokePath[2] > 240)
        // Outside everything: untouched white.
        let outside = rgba(160, 60)
        #expect(outside[0] > 240 && outside[1] > 240 && outside[2] > 240)
    }
}
