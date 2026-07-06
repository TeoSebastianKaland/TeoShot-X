import CoreGraphics
import Testing
@testable import TeoShotKit

struct FrozenAreaCaptureTests {
    // MARK: Crop math (pure)

    @Test func mapsPointsToPixelsAtRetinaScale() {
        let rect = FrozenAreaCapture.pixelCropRect(
            pointRect: CGRect(x: 10, y: 20, width: 100, height: 50),
            scale: 2,
            imagePixelSize: CGSize(width: 2880, height: 1800)
        )
        #expect(rect == CGRect(x: 20, y: 40, width: 200, height: 100))
    }

    @Test func clampsToImageBounds() {
        // Selection hangs off the right/bottom edge of the display.
        let rect = FrozenAreaCapture.pixelCropRect(
            pointRect: CGRect(x: 1400, y: 850, width: 100, height: 100),
            scale: 2,
            imagePixelSize: CGSize(width: 2880, height: 1800)
        )
        #expect(rect == CGRect(x: 2800, y: 1700, width: 80, height: 100))
    }

    @Test func missingTheImageEntirelyIsEmpty() {
        let rect = FrozenAreaCapture.pixelCropRect(
            pointRect: CGRect(x: 5000, y: 5000, width: 10, height: 10),
            scale: 2,
            imagePixelSize: CGSize(width: 2880, height: 1800)
        )
        #expect(rect.isEmpty)
    }

    @Test func nonRetinaScaleIsIdentity() {
        let rect = FrozenAreaCapture.pixelCropRect(
            pointRect: CGRect(x: 3, y: 7, width: 40, height: 30),
            scale: 1,
            imagePixelSize: CGSize(width: 1920, height: 1080)
        )
        #expect(rect == CGRect(x: 3, y: 7, width: 40, height: 30))
    }

    // MARK: End-to-end crop

    /// 200×200pt @2x backdrop with distinct quadrant colors, so a crop's
    /// origin is verifiable from its pixels.
    private func makeQuadrantBackdrop() -> CaptureResult {
        let context = CGContext(
            data: nil, width: 400, height: 400,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // CGContext origin is bottom-left; capture space is top-left.
        // Top-left quadrant (capture space) = bottom half rows in CG space y 200..400.
        func fill(_ rect: CGRect, r: CGFloat, g: CGFloat, b: CGFloat) {
            context.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
            context.fill(rect)
        }
        fill(CGRect(x: 0, y: 200, width: 200, height: 200), r: 1, g: 0, b: 0)   // top-left: red
        fill(CGRect(x: 200, y: 200, width: 200, height: 200), r: 0, g: 1, b: 0) // top-right: green
        fill(CGRect(x: 0, y: 0, width: 200, height: 200), r: 0, g: 0, b: 1)     // bottom-left: blue
        fill(CGRect(x: 200, y: 0, width: 200, height: 200), r: 1, g: 1, b: 0)   // bottom-right: yellow
        return CaptureResult(
            image: context.makeImage()!, scale: 2, displayID: 7, kind: .fullscreen
        )
    }

    private func centerPixelRGB(of image: CGImage) -> (UInt8, UInt8, UInt8) {
        let context = CGContext(
            data: nil, width: 1, height: 1,
            bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.interpolationQuality = .none
        context.draw(
            image,
            in: CGRect(x: -CGFloat(image.width) / 2 + 0.5,
                       y: -CGFloat(image.height) / 2 + 0.5,
                       width: CGFloat(image.width), height: CGFloat(image.height))
        )
        let p = context.data!.bindMemory(to: UInt8.self, capacity: 4)
        return (p[0], p[1], p[2])
    }

    @Test func cropsTheRequestedQuadrantFromTheFrozenBitmap() async throws {
        let backdrop = makeQuadrantBackdrop()

        // Bottom-right quadrant in display points (top-left origin space).
        let result = try await FrozenAreaCapture(
            source: backdrop,
            sourceRect: CGRect(x: 100, y: 100, width: 100, height: 100)
        ).capture()

        #expect(result.pixelSize == CGSize(width: 200, height: 200))
        #expect(result.scale == 2)
        #expect(result.displayID == 7)
        #expect(result.kind == .area)
        let (r, g, b) = centerPixelRGB(of: result.image)
        #expect(r > 200 && g > 200 && b < 60, "bottom-right quadrant is yellow, got (\(r),\(g),\(b))")
    }

    @Test func offBitmapSelectionThrows() async {
        let backdrop = makeQuadrantBackdrop()
        await #expect(throws: CaptureError.invalidCropRect) {
            _ = try await FrozenAreaCapture(
                source: backdrop,
                sourceRect: CGRect(x: 900, y: 900, width: 50, height: 50)
            ).capture()
        }
    }
}
