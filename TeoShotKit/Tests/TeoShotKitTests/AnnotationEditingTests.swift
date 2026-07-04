import CoreGraphics
import Foundation
import Testing
@testable import TeoShotKit

struct AnnotationHitTesterTests {
    @Test func topmostAnnotationWinsWhereLayersOverlap() {
        let bottom = RectangleAnnotation(rect: CGRect(x: 0, y: 0, width: 60, height: 60), fill: .black)
        let top = RectangleAnnotation(rect: CGRect(x: 20, y: 20, width: 60, height: 60), fill: .white)
        let annotations: [Annotation] = [.rectangle(bottom), .rectangle(top)]

        // (30,30) is inside both fills — the later (topmost) layer must win.
        #expect(AnnotationHitTester.annotation(at: CGPoint(x: 30, y: 30), in: annotations)?.id == top.id)
        // (5,5) only hits the bottom one.
        #expect(AnnotationHitTester.annotation(at: CGPoint(x: 5, y: 5), in: annotations)?.id == bottom.id)
        // Far away hits nothing.
        #expect(AnnotationHitTester.annotation(at: CGPoint(x: 500, y: 500), in: annotations) == nil)
    }

    @Test func lineHitsNearTheSegmentOnly() {
        let line = Annotation.line(LineAnnotation(
            start: CGPoint(x: 10, y: 10), end: CGPoint(x: 110, y: 10), lineWidth: 2
        ))
        #expect(AnnotationHitTester.hits(line, at: CGPoint(x: 60, y: 13), tolerance: 6))
        #expect(AnnotationHitTester.hits(line, at: CGPoint(x: 10, y: 10), tolerance: 6))
        #expect(!AnnotationHitTester.hits(line, at: CGPoint(x: 60, y: 30), tolerance: 6))
        // Beyond the endpoint: segment distance, not infinite-line distance.
        #expect(!AnnotationHitTester.hits(line, at: CGPoint(x: 130, y: 10), tolerance: 6))
    }

    @Test func outlinedRectangleHitsBorderNotInterior() {
        let rect = Annotation.rectangle(RectangleAnnotation(
            rect: CGRect(x: 20, y: 20, width: 100, height: 80), lineWidth: 4
        ))
        #expect(AnnotationHitTester.hits(rect, at: CGPoint(x: 20, y: 60), tolerance: 6))   // left edge
        #expect(AnnotationHitTester.hits(rect, at: CGPoint(x: 70, y: 100), tolerance: 6))  // bottom edge
        #expect(!AnnotationHitTester.hits(rect, at: CGPoint(x: 70, y: 60), tolerance: 6))  // hollow center
    }

    @Test func filledRectangleHitsInterior() {
        let rect = Annotation.rectangle(RectangleAnnotation(
            rect: CGRect(x: 20, y: 20, width: 100, height: 80), fill: .black
        ))
        #expect(AnnotationHitTester.hits(rect, at: CGPoint(x: 70, y: 60), tolerance: 6))
    }

    @Test func outlinedEllipseHitsRimNotCenterOrCorner() {
        let ellipse = Annotation.ellipse(EllipseAnnotation(
            rect: CGRect(x: 0, y: 0, width: 100, height: 60), lineWidth: 4
        ))
        #expect(AnnotationHitTester.hits(ellipse, at: CGPoint(x: 50, y: 0), tolerance: 6))  // top rim
        #expect(AnnotationHitTester.hits(ellipse, at: CGPoint(x: 100, y: 30), tolerance: 6)) // right rim
        #expect(!AnnotationHitTester.hits(ellipse, at: CGPoint(x: 50, y: 30), tolerance: 6)) // center
        #expect(!AnnotationHitTester.hits(ellipse, at: CGPoint(x: 3, y: 3), tolerance: 6))   // corner outside rim
    }

    @Test func freehandHitsAlongTheStroke() {
        let freehand = Annotation.freehand(FreehandAnnotation(
            points: [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 50), CGPoint(x: 100, y: 0)],
            lineWidth: 4
        ))
        #expect(AnnotationHitTester.hits(freehand, at: CGPoint(x: 25, y: 28), tolerance: 6))
        #expect(!AnnotationHitTester.hits(freehand, at: CGPoint(x: 50, y: 5), tolerance: 6))
    }

    @Test func counterHitsWithinItsCircle() {
        let counter = Annotation.counter(CounterAnnotation(
            center: CGPoint(x: 40, y: 40), number: 1, diameter: 28
        ))
        #expect(AnnotationHitTester.hits(counter, at: CGPoint(x: 50, y: 40), tolerance: 6))
        #expect(!AnnotationHitTester.hits(counter, at: CGPoint(x: 70, y: 40), tolerance: 6))
    }

    @Test func textHitsItsMeasuredBounds() {
        let text = TextAnnotation(text: "Hello world", origin: CGPoint(x: 10, y: 10), fontSize: 18)
        let bounds = AnnotationRenderer.bounds(of: text)
        #expect(bounds.width > 40) // sanity: measurement produced something real
        #expect(AnnotationHitTester.hits(.text(text), at: CGPoint(x: bounds.midX, y: bounds.midY), tolerance: 6))
        #expect(!AnnotationHitTester.hits(.text(text), at: CGPoint(x: bounds.maxX + 20, y: bounds.midY), tolerance: 6))
    }
}

struct AnnotationGeometryTests {
    @Test func translateMovesEveryKind() {
        let delta = CGSize(width: 7, height: -3)
        let line = Annotation.line(LineAnnotation(start: CGPoint(x: 1, y: 2), end: CGPoint(x: 3, y: 4)))
        let moved = AnnotationGeometry.translated(line, by: delta)
        guard case .line(let movedLine) = moved else { Issue.record("kind changed"); return }
        #expect(movedLine.start == CGPoint(x: 8, y: -1))
        #expect(movedLine.end == CGPoint(x: 10, y: 1))
        #expect(moved.id == line.id)

        let text = Annotation.text(TextAnnotation(text: "t", origin: CGPoint(x: 10, y: 10)))
        guard case .text(let movedText) = AnnotationGeometry.translated(text, by: delta) else {
            Issue.record("kind changed"); return
        }
        #expect(movedText.origin == CGPoint(x: 17, y: 7))

        let freehand = Annotation.freehand(FreehandAnnotation(points: [.zero, CGPoint(x: 1, y: 1)]))
        guard case .freehand(let movedFree) = AnnotationGeometry.translated(freehand, by: delta) else {
            Issue.record("kind changed"); return
        }
        #expect(movedFree.points == [CGPoint(x: 7, y: -3), CGPoint(x: 8, y: -2)])
    }

    @Test func resizeHandleRewritesRectAndFlipsCleanly() {
        let frame = CGRect(x: 10, y: 10, width: 40, height: 30)

        let grown = ResizeHandle.frame(byMoving: .bottomRight, of: frame, to: CGPoint(x: 90, y: 80))
        #expect(grown == CGRect(x: 10, y: 10, width: 80, height: 70))

        let sideOnly = ResizeHandle.frame(byMoving: .right, of: frame, to: CGPoint(x: 100, y: 500))
        #expect(sideOnly == CGRect(x: 10, y: 10, width: 90, height: 30))

        // Dragging the bottom-right corner past the top-left flips the rect.
        let flipped = ResizeHandle.frame(byMoving: .bottomRight, of: frame, to: CGPoint(x: 0, y: 0))
        #expect(flipped == CGRect(x: 0, y: 0, width: 10, height: 10))
    }

    @Test func withResizableFrameScalesFreehandProportionally() {
        let freehand = Annotation.freehand(FreehandAnnotation(
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 10), CGPoint(x: 20, y: 30)]
        ))
        let resized = AnnotationGeometry.withResizableFrame(
            freehand, CGRect(x: 100, y: 100, width: 20, height: 40)
        )
        guard case .freehand(let scaled) = resized else { Issue.record("kind changed"); return }
        #expect(scaled.points == [
            CGPoint(x: 100, y: 100), CGPoint(x: 120, y: 100), CGPoint(x: 120, y: 140),
        ])
    }

    @Test func endpointEditsRewriteLinesAndArrows() {
        let arrow = Annotation.arrow(ArrowAnnotation(start: .zero, end: CGPoint(x: 50, y: 50)))
        let edited = AnnotationGeometry.withEndpoint(arrow, .end, at: CGPoint(x: 99, y: 1))
        guard case .arrow(let editedArrow) = edited else { Issue.record("kind changed"); return }
        #expect(editedArrow.end == CGPoint(x: 99, y: 1))
        #expect(editedArrow.start == .zero)

        #expect(AnnotationGeometry.endpoints(of: arrow)?.end == CGPoint(x: 50, y: 50))
        #expect(AnnotationGeometry.endpoints(of: .text(TextAnnotation(text: "x", origin: .zero))) == nil)
    }

    @Test func boundingRectPadsForStrokeWidth() {
        let rect = Annotation.rectangle(RectangleAnnotation(
            rect: CGRect(x: 10, y: 10, width: 20, height: 20), lineWidth: 8
        ))
        #expect(AnnotationGeometry.boundingRect(of: rect) == CGRect(x: 6, y: 6, width: 28, height: 28))

        #expect(AnnotationGeometry.resizableFrame(of: rect) == CGRect(x: 10, y: 10, width: 20, height: 20))
        #expect(AnnotationGeometry.resizableFrame(of: .counter(CounterAnnotation(center: .zero, number: 1))) == nil)
    }

    @Test func handlePositionsSitOnTheFrame() {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 50)
        #expect(ResizeHandle.topLeft.position(in: frame) == .zero)
        #expect(ResizeHandle.bottom.position(in: frame) == CGPoint(x: 50, y: 50))
        #expect(ResizeHandle.right.position(in: frame) == CGPoint(x: 100, y: 25))
    }
}
