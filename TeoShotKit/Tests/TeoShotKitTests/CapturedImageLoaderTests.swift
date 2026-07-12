import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TeoShotKit

/// The ImageWriter -> CapturedImageLoader round trip: scale survives as
/// DPI, pixels survive exactly. Editable history reconstructs every
/// CaptureResult through this, so a wrong scale here means half- or
/// double-size editor documents.
struct CapturedImageLoaderTests {
    private static let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    private func tempFile(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    private func solidImage(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    @Test func pngRoundTripRecoversRetinaScaleAndPixels() throws {
        let url = try tempFile("retina.png")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let result = CaptureResult(
            image: solidImage(width: 128, height: 96),
            scale: 2, capturedAt: Self.t0, kind: .area
        )
        try ImageWriter.write(result, scaling: .native, format: .png, to: url)

        let loaded = try #require(CapturedImageLoader.load(from: url))
        #expect(loaded.image.width == 128)
        #expect(loaded.image.height == 96)
        #expect(abs(loaded.scale - 2) < 0.01)
    }

    @Test func jpegRoundTripRecoversScaleToo() throws {
        let url = try tempFile("retina.jpg")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let result = CaptureResult(
            image: solidImage(width: 64, height: 64),
            scale: 2, capturedAt: Self.t0, kind: .window
        )
        try ImageWriter.write(result, scaling: .native, format: .jpeg, to: url)

        let loaded = try #require(CapturedImageLoader.load(from: url))
        #expect(loaded.image.width == 64)
        #expect(abs(loaded.scale - 2) < 0.01)
    }

    @Test func downscaled1xSaveLoadsAsScaleOne() throws {
        // A user save with downscaling: the file IS 1x, and must reload as
        // such — reconstructing it at the capture's native scale would
        // half-size the editor document.
        let url = try tempFile("downscaled.png")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let result = CaptureResult(
            image: solidImage(width: 128, height: 96),
            scale: 2, capturedAt: Self.t0, kind: .area
        )
        try ImageWriter.write(result, scaling: .downscaled1x, format: .png, to: url)

        let loaded = try #require(CapturedImageLoader.load(from: url))
        #expect(loaded.image.width == 64)
        #expect(loaded.image.height == 48)
        #expect(abs(loaded.scale - 1) < 0.01)
    }

    @Test func dpiLessFileDefaultsToScaleOne() throws {
        // Foreign files (not written by ImageWriter) may carry no DPI at
        // all — e.g. a bare CGImageDestination write. Scale must be 1.
        let url = try tempFile("bare.png")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let destination = try #require(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, solidImage(width: 32, height: 32), nil)
        #expect(CGImageDestinationFinalize(destination))

        let loaded = try #require(CapturedImageLoader.load(from: url))
        #expect(loaded.image.width == 32)
        #expect(loaded.scale == 1)
    }

    @Test func missingFileLoadsAsNil() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).png")
        #expect(CapturedImageLoader.load(from: url) == nil)
    }

    @Test func historyKindMapsBackToCaptureKindForStillsOnly() {
        for kind in CaptureKind.allCases {
            #expect(HistoryItemKind(captureKind: kind).captureKind == kind)
        }
        #expect(HistoryItemKind.recording.captureKind == nil)
    }
}
