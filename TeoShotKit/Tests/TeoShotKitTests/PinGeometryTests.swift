import CoreGraphics
import Testing
@testable import TeoShotKit

struct PinGeometryTests {
    private let visible = CGRect(x: 0, y: 85, width: 1440, height: 785)

    @Test func smallCaptureIsCenteredAtPointSize() {
        let frame = PinGeometry.initialFrame(
            imagePointSize: CGSize(width: 400, height: 300),
            visibleFrame: visible, index: 0
        )
        #expect(frame.size == CGSize(width: 400, height: 300), "small pins are never scaled")
        #expect(abs(frame.midX - visible.midX) < 0.5)
        #expect(abs(frame.midY - visible.midY) < 0.5)
        #expect(visible.contains(frame))
    }

    @Test func oversizedCaptureScalesDownPreservingAspect() {
        // A fullscreen 2x capture: 1440×900 points on a 1440×785 visible frame.
        let frame = PinGeometry.initialFrame(
            imagePointSize: CGSize(width: 1440, height: 900),
            visibleFrame: visible, index: 0
        )
        #expect(frame.width <= visible.width * PinGeometry.maxFraction + 1)
        #expect(frame.height <= visible.height * PinGeometry.maxFraction + 1)
        let aspect = frame.width / frame.height
        #expect(abs(aspect - 1440.0 / 900.0) < 0.01, "aspect ratio must survive the fit")
        #expect(visible.contains(frame))
    }

    @Test func consecutivePinsCascadeDownRight() {
        let size = CGSize(width: 400, height: 300)
        let first = PinGeometry.initialFrame(imagePointSize: size, visibleFrame: visible, index: 0)
        let second = PinGeometry.initialFrame(imagePointSize: size, visibleFrame: visible, index: 1)
        #expect(second.minX - first.minX == PinGeometry.cascadeStep)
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
