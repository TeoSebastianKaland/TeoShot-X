import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import TeoShotKit

@MainActor
struct ScrollCaptureSessionTests {
    private let width = 320
    private let frameHeight = 400

    /// Fixture RGBA rows → a BGRA pixel-buffer sample, the same shape the
    /// SCK stream delivers in production.
    private func sampleBuffer(
        rgba: [UInt8], width: Int, height: Int, at seconds: Double
    ) -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixelBuffer
        )
        let pb = pixelBuffer!
        CVPixelBufferLockBaseAddress(pb, [])
        let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(pb)
        for y in 0..<height {
            for x in 0..<width {
                let src = (y * width + x) * 4
                let dst = y * stride + x * 4
                base[dst] = rgba[src + 2]     // B
                base[dst + 1] = rgba[src + 1] // G
                base[dst + 2] = rgba[src]     // R
                base[dst + 3] = rgba[src + 3] // A
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &format
        )
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 8),
            presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 600),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pb,
            formatDescription: format!, sampleTiming: &timing, sampleBufferOut: &sample
        )
        return sample!
    }

    @Test func endToEndScrollReconstructsTheSource() async throws {
        let sourceHeight = 1600
        let fixture = ScrollFixture.makeTallSource(width: width, height: sourceHeight)
        let source = FakeFrameSource()
        let session = ScrollCaptureSession(source: source, scale: 2)

        try await session.start()
        #expect(session.state == .capturing)

        var t = 0.0
        for y in stride(from: 0, through: sourceHeight - frameHeight, by: 240) {
            let slice = Array(fixture[(y * width * 4)..<((y + frameHeight) * width * 4)])
            source.push(sampleBuffer(rgba: slice, width: width, height: frameHeight, at: t))
            t += 0.125
            // Let the ordered consumer drain — production arrives at 8fps.
            try await Task.sleep(for: .milliseconds(30))
        }
        let lastY = sourceHeight - frameHeight
        let lastSlice = Array(fixture[(lastY * width * 4)..<((lastY + frameHeight) * width * 4)])
        source.push(sampleBuffer(rgba: lastSlice, width: width, height: frameHeight, at: t))
        try await Task.sleep(for: .milliseconds(60))

        let (result, stitch) = try await session.stop()

        #expect(session.state == .finished)
        #expect(result.kind == .scrolling)
        #expect(result.scale == 2)
        #expect(result.image.width == width)
        #expect(result.image.height == sourceHeight, "full source reconstructed")
        #expect(stitch.gaps == 0)
        let identical = ScrollFixture.pixels(of: result.image) == fixture
        #expect(identical, "BGRA→CGImage→stitch pipeline must be pixel-faithful")
        #expect(session.framesProcessed == stitch.framesAppended)
    }

    @Test func stopWithoutScrollingYieldsSingleViewport() async throws {
        let fixture = ScrollFixture.makeTallSource(width: width, height: frameHeight)
        let source = FakeFrameSource()
        let session = ScrollCaptureSession(source: source, scale: 2)
        try await session.start()

        // The user never scrolls: the same viewport arrives repeatedly.
        for i in 0..<5 {
            source.push(sampleBuffer(rgba: fixture, width: width, height: frameHeight, at: Double(i) * 0.125))
            try await Task.sleep(for: .milliseconds(25))
        }
        let (result, stitch) = try await session.stop()

        #expect(result.image.height == frameHeight, "no scroll → exactly one viewport")
        #expect(stitch.duplicates == 4)
        #expect(stitch.joins == 0)
    }

    @Test func cancelStopsTheSourceAndDeliversNothing() async throws {
        let source = FakeFrameSource()
        let session = ScrollCaptureSession(source: source, scale: 2)
        try await session.start()
        await session.cancel()
        #expect(session.state == .cancelled)
        #expect(source.stopped)
        await #expect(throws: ScrollCaptureError.invalidTransition) {
            _ = try await session.stop()
        }
    }
}
