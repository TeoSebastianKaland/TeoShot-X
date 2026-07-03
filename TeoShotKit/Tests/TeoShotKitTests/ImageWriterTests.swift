import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TeoShotKit

struct ImageWriterTests {
    private func tempFile(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)
    }

    private struct Decoded {
        let pixelWidth: Int
        let pixelHeight: Int
        let dpi: Double
        let type: UTType?
    }

    private func decode(_ url: URL) throws -> Decoded {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try #require(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
        return Decoded(
            pixelWidth: props[kCGImagePropertyPixelWidth] as? Int ?? -1,
            pixelHeight: props[kCGImagePropertyPixelHeight] as? Int ?? -1,
            dpi: props[kCGImagePropertyDPIWidth] as? Double ?? -1,
            type: (CGImageSourceGetType(source) as String?).flatMap(UTType.init)
        )
    }

    // 8x4 pixels at 2x scale = 4x2 points.
    private func retinaResult() -> CaptureResult {
        CaptureResult(image: makeTestImage(width: 8, height: 4), scale: 2, kind: .fullscreen)
    }

    @Test func nativeScalingKeepsEveryPixelAndEmbedsRetinaDPI() throws {
        let url = tempFile("png")
        defer { try? FileManager.default.removeItem(at: url) }

        try ImageWriter.write(retinaResult(), scaling: .native, format: .png, to: url)

        let decoded = try decode(url)
        #expect(decoded.pixelWidth == 8)
        #expect(decoded.pixelHeight == 4)
        #expect(decoded.dpi == 144)
        #expect(decoded.type == .png)
    }

    @Test func downscaled1xResamplesToPointSizeAt72DPI() throws {
        let url = tempFile("png")
        defer { try? FileManager.default.removeItem(at: url) }

        try ImageWriter.write(retinaResult(), scaling: .downscaled1x, format: .png, to: url)

        let decoded = try decode(url)
        #expect(decoded.pixelWidth == 4)
        #expect(decoded.pixelHeight == 2)
        #expect(decoded.dpi == 72)
    }

    @Test func nonRetinaCaptureIsNeverUpOrDownscaled() throws {
        let url = tempFile("png")
        defer { try? FileManager.default.removeItem(at: url) }
        let result = CaptureResult(image: makeTestImage(width: 8, height: 4), scale: 1, kind: .area)

        try ImageWriter.write(result, scaling: .downscaled1x, format: .png, to: url)

        let decoded = try decode(url)
        #expect(decoded.pixelWidth == 8)
        #expect(decoded.pixelHeight == 4)
        #expect(decoded.dpi == 72)
    }

    @Test func jpegFormatProducesAReadableJPEG() throws {
        let url = tempFile("jpeg")
        defer { try? FileManager.default.removeItem(at: url) }

        try ImageWriter.write(retinaResult(), scaling: .native, format: .jpeg, to: url)

        let decoded = try decode(url)
        #expect(decoded.type == .jpeg)
        #expect(decoded.pixelWidth == 8)
    }
}
