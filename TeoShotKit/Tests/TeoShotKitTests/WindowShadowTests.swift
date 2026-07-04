import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import TeoShotKit

struct WindowShadowTests {
    /// Opaque solid-red test window.
    private func redResult(width: Int = 8, height: Int = 6, scale: CGFloat = 2) -> CaptureResult {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return CaptureResult(image: context.makeImage()!, scale: scale, kind: .window)
    }

    private func rgba(of image: CGImage, x: Int, y: Int) -> [UInt8] {
        let context = CGContext(
            data: nil, width: 1, height: 1,
            bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(
            x: -CGFloat(x), y: -CGFloat(image.height - 1 - y),
            width: CGFloat(image.width), height: CGFloat(image.height)
        ))
        let data = context.data!.bindMemory(to: UInt8.self, capacity: 4)
        return [data[0], data[1], data[2], data[3]]
    }

    @Test func canvasGrowsByTheMarginOnEverySide() {
        let result = redResult(width: 8, height: 6, scale: 2)
        let composited = WindowShadow.composited(result)

        let marginPixels = Int(WindowShadow.marginPoints * 2)
        #expect(composited.image.width == 8 + marginPixels * 2)
        #expect(composited.image.height == 6 + marginPixels * 2)
        #expect(composited.scale == 2)
        #expect(composited.kind == .window)
        #expect(composited.capturedAt == result.capturedAt)
    }

    @Test func windowPixelsSurviveUntouchedAndCornersStayTransparent() {
        let result = redResult(width: 8, height: 6, scale: 1)
        let composited = WindowShadow.composited(result)
        let margin = Int(WindowShadow.marginPoints)

        // Center of the window region: still fully opaque red.
        let center = rgba(of: composited.image, x: margin + 4, y: margin + 3)
        #expect(center[0] > 250 && center[3] == 255)

        // The far corner is beyond any shadow reach: fully transparent.
        let corner = rgba(of: composited.image, x: 0, y: 0)
        #expect(corner[3] == 0)
    }

    @Test func jpegWritingFlattensTransparencyToWhite() throws {
        let composited = WindowShadow.composited(redResult(scale: 1))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("jpeg")
        defer { try? FileManager.default.removeItem(at: url) }

        try ImageWriter.write(composited, scaling: .native, format: .jpeg, to: url)

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        // The transparent corner must decode white, not black.
        let corner = rgba(of: decoded, x: 0, y: 0)
        #expect(corner[0] > 240 && corner[1] > 240 && corner[2] > 240)
    }
}
