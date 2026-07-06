import CoreGraphics
import Testing
@testable import TeoShotKit

struct WebcamGeometryTests {
    private let visible = CGRect(x: 0, y: 85, width: 1440, height: 785)

    @Test func circleDimensionsAreSquareAndMonotonic() {
        var previous: CGFloat = 0
        for size in WebcamSize.allCases {
            let d = WebcamGeometry.dimensions(shape: .circle, size: size)
            #expect(d.width == d.height, "a circle bubble is square")
            #expect(d.width > previous, "sizes must grow small → large")
            previous = d.width
        }
    }

    @Test func rectangleDimensionsAre16by9AndMonotonic() {
        var previous: CGFloat = 0
        for size in WebcamSize.allCases {
            let d = WebcamGeometry.dimensions(shape: .roundedRectangle, size: size)
            #expect(abs(d.width / d.height - 16.0 / 9.0) < 0.02, "rect bubble is 16:9")
            #expect(d.width > previous)
            previous = d.width
        }
    }

    @Test func defaultOriginIsBottomRightInsideVisibleFrame() {
        let size = WebcamGeometry.dimensions(shape: .circle, size: .medium)
        let origin = WebcamGeometry.defaultOrigin(size: size, visibleFrame: visible)
        let frame = CGRect(origin: origin, size: size)
        #expect(visible.contains(frame))
        #expect(frame.maxX == visible.maxX - WebcamGeometry.margin)
        #expect(frame.minY == visible.minY + WebcamGeometry.margin)
    }

    @Test func clampKeepsInteriorPositionsUntouched() {
        let size = CGSize(width: 190, height: 190)
        let inside = CGPoint(x: 500, y: 300)
        #expect(WebcamGeometry.clampedOrigin(inside, size: size, visibleFrame: visible) == inside)
    }

    @Test func clampPullsOffscreenPositionsBack() {
        let size = CGSize(width: 190, height: 190)
        // Dragged past the top-right corner.
        let outside = CGPoint(x: 2000, y: 2000)
        let clamped = WebcamGeometry.clampedOrigin(outside, size: size, visibleFrame: visible)
        #expect(CGRect(origin: clamped, size: size).maxX == visible.maxX)
        #expect(CGRect(origin: clamped, size: size).maxY == visible.maxY)
        // Below the dock line.
        let under = CGPoint(x: 100, y: 0)
        #expect(WebcamGeometry.clampedOrigin(under, size: size, visibleFrame: visible).y == visible.minY)
    }

    @Test func oversizedBubblePinsToFrameOrigin() {
        let huge = CGSize(width: 3000, height: 3000)
        let clamped = WebcamGeometry.clampedOrigin(
            CGPoint(x: 900, y: 900), size: huge, visibleFrame: visible
        )
        #expect(clamped == CGPoint(x: visible.minX, y: visible.minY))
    }
}
