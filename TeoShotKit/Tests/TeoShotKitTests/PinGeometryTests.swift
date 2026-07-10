import CoreGraphics
import Testing
@testable import TeoShotKit

struct PinGeometryTests {
    private let visible = CGRect(x: 0, y: 85, width: 1440, height: 785)

    @Test func subCapCaptureKeepsPointSizeInTheTopRightCorner() {
        let frame = PinGeometry.initialFrame(
            imagePointSize: CGSize(width: 300, height: 200),
            visibleFrame: visible, index: 0
        )
        #expect(frame.size == CGSize(width: 300, height: 200), "sub-cap pins are never scaled")
        #expect(frame.maxX == visible.maxX - PinGeometry.cornerMargin)
        #expect(frame.maxY == visible.maxY - PinGeometry.cornerMargin, "pins open at the top (bottom-left origin: top = maxY)")
        #expect(visible.contains(frame))
    }

    @Test func largeCaptureCapsTheLongestSideAtMaxInitialDimension() {
        // A fullscreen 2x capture: 1440×900 points opens SMALL, not 80% of screen.
        let frame = PinGeometry.initialFrame(
            imagePointSize: CGSize(width: 1440, height: 900),
            visibleFrame: visible, index: 0
        )
        #expect(frame.width == PinGeometry.maxInitialDimension)
        #expect(max(frame.width, frame.height) <= PinGeometry.maxInitialDimension)
        let aspect = frame.width / frame.height
        #expect(abs(aspect - 1440.0 / 900.0) < 0.01, "aspect ratio must survive the fit")
        #expect(visible.contains(frame))
    }

    @Test func tallScrollingCanvasCapsHeightNotWidth() {
        // A stitched scroll: 700×2800 points → height rules the fit.
        let size = PinGeometry.fittedSize(
            imagePointSize: CGSize(width: 700, height: 2800), visibleFrame: visible
        )
        #expect(size.height == PinGeometry.maxInitialDimension)
        #expect(size.width == 80, "700 × (320/2800) = 80")
    }

    @Test func consecutivePinsCascadeDownLeftFromTheCorner() {
        let size = CGSize(width: 300, height: 200)
        let first = PinGeometry.initialFrame(imagePointSize: size, visibleFrame: visible, index: 0)
        let second = PinGeometry.initialFrame(imagePointSize: size, visibleFrame: visible, index: 1)
        #expect(first.minX - second.minX == PinGeometry.cascadeStep, "cascade steps LEFT from the right edge")
        #expect(first.minY - second.minY == PinGeometry.cascadeStep, "cascade steps DOWN (bottom-left origin)")
    }

    @Test func deepCascadeStaysOnScreen() {
        let size = CGSize(width: 900, height: 600)
        for index in 0..<40 {
            let frame = PinGeometry.initialFrame(
                imagePointSize: size, visibleFrame: visible, index: index
            )
            #expect(visible.contains(frame), "pin \(index) must stay fully visible")
        }
    }

    @Test func neverUpscalesTinyCaptures() {
        #expect(PinGeometry.fittedSize(
            imagePointSize: CGSize(width: 60, height: 40), visibleFrame: visible
        ) == CGSize(width: 60, height: 40))
    }

    @Test func absurdlySmallVisibleFrameStillBoundsThePin() {
        // The maxFraction guard outranks the 320 cap when the screen is tiny.
        let tiny = CGRect(x: 0, y: 0, width: 300, height: 200)
        let size = PinGeometry.fittedSize(
            imagePointSize: CGSize(width: 4000, height: 4000), visibleFrame: tiny
        )
        #expect(size.width <= tiny.width * PinGeometry.maxFraction + 1)
        #expect(size.height <= tiny.height * PinGeometry.maxFraction + 1)
    }

    @Test func clampPullsOffscreenOriginsBack() {
        let size = CGSize(width: 200, height: 150)
        let clamped = PinGeometry.clampedOrigin(
            CGPoint(x: 5000, y: -400), size: size, visibleFrame: visible
        )
        let frame = CGRect(origin: clamped, size: size)
        #expect(frame.maxX == visible.maxX)
        #expect(frame.minY == visible.minY)
    }
}
