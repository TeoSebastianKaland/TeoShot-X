import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import Observation

public enum ScrollCaptureError: Error, Equatable, Sendable {
    case invalidTransition
    case frameConversionFailed
}

/// CMSampleBuffer isn't Sendable, but this handoff is single-producer /
/// single-consumer: the source queue yields, one consumer loop reads, and
/// nothing touches the buffer concurrently.
struct SampleBox: @unchecked Sendable {
    let buffer: CMSampleBuffer
}

/// One scrolling capture: a region frame feed (any FrameSource — the
/// production SCStreamFrameSource at low fps, fakes in tests) flows
/// through a CMSampleBuffer→CGImage adapter into the ScrollStitcher.
/// Frames are processed strictly in arrival order on a dedicated actor;
/// backlog drops NEWEST-skipping-frames rather than queueing unboundedly —
/// the stitcher's overlap detection absorbs bigger scroll steps, a memory
/// spike it should not.
@Observable @MainActor
public final class ScrollCaptureSession {
    public enum State: Equatable, Sendable {
        case idle, capturing, finished, cancelled, failed
    }

    public private(set) var state: State = .idle
    /// Live numbers for the control chip.
    public private(set) var framesProcessed = 0
    public private(set) var canvasRows = 0

    private let source: any FrameSource
    private let scale: CGFloat
    private let processor: ScrollFrameProcessor
    private var consumeTask: Task<Void, Never>?
    private var feed: AsyncStream<SampleBox>.Continuation?

    /// `scale`: pixels per point of the captured region, carried into the
    /// CaptureResult so retina saves stay correct.
    public init(
        source: any FrameSource,
        scale: CGFloat,
        options: StitchOptions = StitchOptions()
    ) {
        self.source = source
        self.scale = scale
        processor = ScrollFrameProcessor(options: options)
    }

    public func start() async throws {
        guard state == .idle else { throw ScrollCaptureError.invalidTransition }
        let (stream, continuation) = AsyncStream.makeStream(
            of: SampleBox.self,
            bufferingPolicy: .bufferingNewest(4)
        )
        feed = continuation
        source.handler = { @Sendable buffer in continuation.yield(SampleBox(buffer: buffer)) }
        let processor = processor
        consumeTask = Task { [weak self] in
            for await box in stream {
                let progress = await processor.process(box)
                await MainActor.run {
                    guard let self, let progress else { return }
                    self.framesProcessed = progress.frames
                    self.canvasRows = progress.rows
                }
            }
        }
        do {
            try await source.start()
        } catch {
            state = .failed
            feed?.finish()
            throw error
        }
        state = .capturing
    }

    /// Stops the feed, drains in-flight frames, and stitches. The stitch
    /// summary rides along so the caller can surface gap/ambiguity counts.
    public func stop() async throws -> (result: CaptureResult, stitch: StitchResult) {
        guard state == .capturing else { throw ScrollCaptureError.invalidTransition }
        await source.stop()
        feed?.finish()
        await consumeTask?.value
        do {
            let stitch = try await processor.finish()
            state = .finished
            let result = CaptureResult(image: stitch.image, scale: scale, kind: .scrolling)
            return (result, stitch)
        } catch {
            state = .failed
            throw error
        }
    }

    public func cancel() async {
        guard state == .idle || state == .capturing else { return }
        await source.stop()
        feed?.finish()
        await consumeTask?.value
        state = .cancelled
    }
}

/// Order-preserving frame processing: the conversion and the
/// (non-Sendable) stitcher live here, fed by exactly one consumer loop.
actor ScrollFrameProcessor {
    struct Progress: Sendable {
        let frames: Int
        let rows: Int
    }

    private let stitcher: ScrollStitcher

    init(options: StitchOptions) {
        stitcher = ScrollStitcher(options: options)
    }

    /// Converts and appends one frame. A frame that fails conversion or
    /// append is dropped (nil) — one bad frame must not kill the scroll.
    func process(_ box: SampleBox) -> Progress? {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(box.buffer),
              let cgImage = Self.cgImage(from: pixelBuffer) else { return nil }
        guard (try? stitcher.append(cgImage)) != nil else { return nil }
        return Progress(frames: stitcher.framesAppended, rows: stitcher.canvasRowCount)
    }

    func finish() throws -> StitchResult {
        try stitcher.finish()
    }

    /// Deterministic BGRA pixel-buffer → CGImage: wraps the buffer bytes
    /// in a CGContext directly. No CoreImage — CI's render pipeline can
    /// color-manage or reorient, and the stitcher needs byte-faithful,
    /// top-down rows.
    private static func cgImage(from pixelBuffer: CVPixelBuffer) -> CGImage? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else {
            return nil
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer),
              let context = CGContext(
                  data: base,
                  width: CVPixelBufferGetWidth(pixelBuffer),
                  height: CVPixelBufferGetHeight(pixelBuffer),
                  bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                      | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        return context.makeImage() // copies; safe past the unlock
    }
}
