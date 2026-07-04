import AVFoundation
import CoreMedia
import Foundation
import Observation

public enum RecordingState: Equatable, Sendable {
    case idle, recording, paused, finished, cancelled, failed
}

public enum RecordingError: Error, Equatable, Sendable {
    case invalidTransition
    case writerFailed
    case noFramesCaptured
}

/// What a finished recording hands to the delivery layer: a movie file in
/// the temp directory plus the metadata naming and the QAO need.
public struct RecordingResult: Equatable, Sendable {
    public let url: URL
    public let duration: TimeInterval
    public let frameCount: Int
    public let startedAt: Date
}

/// One screen recording: a long-running stateful session, deliberately a
/// PARALLEL path to the one-shot Capturable pipeline. Frames stream from
/// the source straight into an AVAssetWriter-backed temp file — nothing
/// buffers in memory, so duration is bounded by disk, not RAM.
@Observable @MainActor
public final class RecordingSession {
    public private(set) var state: RecordingState = .idle
    public let outputURL: URL

    private let source: any FrameSource
    private let core: RecordingWriterCore
    private let now: @Sendable () -> CMTime
    private var startedAt = Date()

    public init(
        source: any FrameSource,
        outputDirectory: URL = FileManager.default.temporaryDirectory,
        now: @escaping @Sendable () -> CMTime = { CMClockGetTime(CMClockGetHostTimeClock()) }
    ) {
        self.source = source
        self.now = now
        outputURL = outputDirectory
            .appendingPathComponent("TeoShotRecording-\(UUID().uuidString)")
            .appendingPathExtension("mp4")
        core = RecordingWriterCore(outputURL: outputURL)
    }

    /// Seconds of recorded material so far: anchored at the first written
    /// frame and frozen while paused — the same timeline the file gets, so
    /// an elapsed display cannot drift from the saved duration.
    public var elapsed: TimeInterval { core.recordedElapsed(at: now()) }

    public func start() async throws {
        guard state == .idle else { throw RecordingError.invalidTransition }
        startedAt = Date()
        let core = core
        source.handler = { @Sendable buffer in core.append(buffer) }
        do {
            try await source.start()
        } catch {
            state = .failed
            throw error
        }
        state = .recording
    }

    public func pause() throws {
        guard state == .recording else { throw RecordingError.invalidTransition }
        core.pause(at: now())
        state = .paused
    }

    public func resume() throws {
        guard state == .paused else { throw RecordingError.invalidTransition }
        core.resume(at: now())
        state = .recording
    }

    public func stop() async throws -> RecordingResult {
        guard state == .recording || state == .paused else {
            throw RecordingError.invalidTransition
        }
        await source.stop()
        do {
            let summary = try await core.finish()
            state = .finished
            return RecordingResult(
                url: outputURL,
                duration: summary.duration,
                frameCount: summary.frameCount,
                startedAt: startedAt
            )
        } catch {
            state = .failed
            throw error
        }
    }

    /// Abandons the recording and removes the temp file. Legal from any
    /// non-final state.
    public func discard() async {
        guard state == .idle || state == .recording || state == .paused else { return }
        await source.stop()
        core.cancel()
        try? FileManager.default.removeItem(at: outputURL)
        state = .cancelled
    }
}

/// The off-main half: appends arrive on the source's queue, so all writer
/// state lives behind one lock. The writer is created lazily from the
/// first frame's dimensions and writes to disk from that moment on.
final class RecordingWriterCore: @unchecked Sendable {
    private let lock = NSLock()
    private let outputURL: URL
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var retimer = SampleRetimer()
    private var sessionStarted = false
    private var firstPTS: CMTime?
    private var lastPTS: CMTime?
    private var lastDuration: CMTime = .invalid
    private var frameCount = 0
    private var droppedFrames = 0

    init(outputURL: URL) {
        self.outputURL = outputURL
    }

    func append(_ buffer: CMSampleBuffer) {
        lock.lock()
        defer { lock.unlock() }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(buffer) else { return }
        guard let outPTS = retimer.retimed(buffer.presentationTimeStamp) else { return }

        if writer == nil {
            configureWriter(width: CVPixelBufferGetWidth(pixelBuffer),
                            height: CVPixelBufferGetHeight(pixelBuffer))
        }
        guard let writer, let input, writer.status == .writing else { return }

        if !sessionStarted {
            writer.startSession(atSourceTime: outPTS)
            sessionStarted = true
        }
        // Bounded backpressure: give the encoder up to 50ms to drain
        // (SCK's queueDepth absorbs the stall); past that, drop the frame
        // rather than stall the capture queue indefinitely.
        var waitedMicroseconds = 0
        while !input.isReadyForMoreMediaData && waitedMicroseconds < 50_000 {
            usleep(2000)
            waitedMicroseconds += 2000
        }
        guard input.isReadyForMoreMediaData,
              let retimedBuffer = retime(buffer, to: outPTS) else {
            droppedFrames += 1
            return
        }
        guard input.append(retimedBuffer) else { return }

        if firstPTS == nil { firstPTS = outPTS }
        lastPTS = outPTS
        lastDuration = buffer.duration
        frameCount += 1
    }

    func pause(at time: CMTime) {
        lock.lock()
        defer { lock.unlock() }
        retimer.pause(at: time)
    }

    func resume(at time: CMTime) {
        lock.lock()
        defer { lock.unlock() }
        retimer.resume(at: time)
    }

    /// Recorded material up to `time`, on the retimed (pause-free) timeline.
    /// Zero until the first frame lands.
    func recordedElapsed(at time: CMTime) -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        guard let firstPTS else { return 0 }
        let position = retimer.outputPosition(for: time)
        return max(0, CMTimeGetSeconds(CMTimeSubtract(position, firstPTS)))
    }

    func finish() async throws -> (duration: TimeInterval, frameCount: Int) {
        let (finishingWriter, summary) = try prepareForFinish()
        await finishingWriter.finishWriting()
        guard finishingWriter.status == .completed else { throw RecordingError.writerFailed }
        return summary
    }

    private func prepareForFinish() throws -> (AVAssetWriter, (TimeInterval, Int)) {
        lock.lock()
        defer { lock.unlock() }
        guard let writer, let input, frameCount > 0, let firstPTS, let lastPTS else {
            throw RecordingError.noFramesCaptured
        }
        input.markAsFinished()
        var span = CMTimeSubtract(lastPTS, firstPTS)
        if lastDuration.isValid && lastDuration != .zero {
            span = CMTimeAdd(span, lastDuration)
        }
        return (writer, (CMTimeGetSeconds(span), frameCount))
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        writer?.cancelWriting()
    }

    private func configureWriter(width: Int, height: Int) {
        guard let newWriter = try? AVAssetWriter(outputURL: outputURL, fileType: .mp4) else { return }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let newInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        newInput.expectsMediaDataInRealTime = true
        guard newWriter.canAdd(newInput) else { return }
        newWriter.add(newInput)
        guard newWriter.startWriting() else { return }
        writer = newWriter
        input = newInput
    }

    private func retime(_ buffer: CMSampleBuffer, to pts: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(
            duration: buffer.duration,
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var retimed: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: buffer,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleBufferOut: &retimed
        )
        return retimed
    }
}
