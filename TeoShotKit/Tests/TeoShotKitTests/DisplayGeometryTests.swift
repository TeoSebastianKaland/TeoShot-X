import CoreGraphics
import Testing
@testable import TeoShotKit

struct DisplayGeometryTests {
    // MARK: Rect normalization

    @Test(arguments: [
        (CGPoint(x: 10, y: 20), CGPoint(x: 110, y: 80)),   // down-right
        (CGPoint(x: 110, y: 80), CGPoint(x: 10, y: 20)),   // up-left
        (CGPoint(x: 10, y: 80), CGPoint(x: 110, y: 20)),   // up-right
        (CGPoint(x: 110, y: 20), CGPoint(x: 10, y: 80)),   // down-left
    ])
    func dragFromAnyCornerNormalizesToSameRect(a: CGPoint, b: CGPoint) {
        #expect(DisplayGeometry.normalizedRect(from: a, to: b)
            == CGRect(x: 10, y: 20, width: 100, height: 60))
    }

    @Test func zeroDragYieldsEmptyRect() {
        let rect = DisplayGeometry.normalizedRect(
            from: CGPoint(x: 5, y: 5), to: CGPoint(x: 5, y: 5)
        )
        #expect(rect.isEmpty)
    }

    // MARK: Clamping

    @Test func offEdgeDragClampsToDisplayBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let wild = CGRect(x: -50, y: 700, width: 300, height: 400)

        #expect(DisplayGeometry.clamped(wild, to: bounds)
            == CGRect(x: 0, y: 700, width: 250, height: 200))
    }

    @Test func fullyOutsideRectClampsToZero() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let outside = CGRect(x: 2000, y: 2000, width: 10, height: 10)

        #expect(DisplayGeometry.clamped(outside, to: bounds) == .zero)
    }

    // MARK: Whole-point rounding

    @Test func fractionalRectRoundsToWholePoints() {
        let rect = CGRect(x: 10.4, y: 20.6, width: 100.2, height: 50.9)
        let rounded = DisplayGeometry.wholePointRect(rect)

        // maxX 110.6 → 111, maxY 71.5 → 72; edges round independently.
        #expect(rounded == CGRect(x: 10, y: 21, width: 101, height: 51))
        // Edges round independently so the rect never drifts.
        #expect(rounded.maxX == rect.maxX.rounded())
        #expect(rounded.maxY == rect.maxY.rounded())
    }

    // MARK: Point → display mapping

    private let mainFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let leftFrame = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
    private let aboveFrame = CGRect(x: 200, y: 900, width: 1600, height: 1200)

    @Test func pointMapsToItsDisplay() {
        let frames = [mainFrame, leftFrame, aboveFrame]

        #expect(DisplayGeometry.frameIndex(containing: CGPoint(x: 700, y: 400), frames: frames) == 0)
        #expect(DisplayGeometry.frameIndex(containing: CGPoint(x: -1000, y: 500), frames: frames) == 1)
        #expect(DisplayGeometry.frameIndex(containing: CGPoint(x: 800, y: 1500), frames: frames) == 2)
        #expect(DisplayGeometry.frameIndex(containing: CGPoint(x: 5000, y: 5000), frames: frames) == nil)
    }

    @Test func sharedEdgeBelongsToTheFrameOwningItsMinEdge() {
        let frames = [mainFrame, aboveFrame]
        // y = 900 is mainFrame.maxY (exclusive) and aboveFrame.minY (inclusive).
        #expect(DisplayGeometry.frameIndex(containing: CGPoint(x: 700, y: 900), frames: frames) == 1)
    }

    // MARK: Global → display-local top-left conversion

    @Test func globalPointConvertsToTopLeftLocalOnMainDisplay() {
        // Bottom-left global (100, 100) on a 900pt-tall display is 800pt
        // from the top.
        #expect(DisplayGeometry.topLeftLocalPoint(
            fromGlobal: CGPoint(x: 100, y: 100), screenFrame: mainFrame
        ) == CGPoint(x: 100, y: 800))
    }

    @Test func globalPointConvertsOnSecondaryDisplayWithNegativeOrigin() {
        // leftFrame spans x ∈ [-1920, 0), y ∈ [0, 1080).
        #expect(DisplayGeometry.topLeftLocalPoint(
            fromGlobal: CGPoint(x: -1820, y: 1000), screenFrame: leftFrame
        ) == CGPoint(x: 100, y: 80))
    }

    @Test func globalPointConvertsOnDisplayAboveMain() {
        // aboveFrame spans y ∈ [900, 2100); global y 2000 is 100pt below its top.
        #expect(DisplayGeometry.topLeftLocalPoint(
            fromGlobal: CGPoint(x: 300, y: 2000), screenFrame: aboveFrame
        ) == CGPoint(x: 100, y: 100))
    }
}
