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
/// buffers in memory, so duration is bounded by disk, not RAM. System
/// audio (from the same screen stream) and the microphone (a separate tap)
/// ride the SAME retimer as video, so a pause removes the same span from
/// every track and they stay aligned.
@Observable @MainActor
public final class RecordingSession {
    public private(set) var state: RecordingState = .idle
    public let outputURL: URL

    private let source: any FrameSource
    private let includesSystemAudio: Bool
    private let micSource: (any MicrophoneSource)?
    private let core: RecordingWriterCore
    private let now: @Sendable () -> CMTime
    private var startedAt = Date()

    public init(
        source: any FrameSource,
        includesSystemAudio: Bool = false,
        micSource: (any MicrophoneSource)? = nil,
        outputDirectory: URL = FileManager.default.temporaryDirectory,
        now: @escaping @Sendable () -> CMTime = { CMClockGetTime(CMClockGetHostTimeClock()) }
    ) {
        self.source = source
        self.includesSystemAudio = includesSystemAudio
        self.micSource = micSource
        self.now = now
        outputURL = outputDirectory
            .appendingPathComponent("TeoShotRecording-\(UUID().uuidString)")
            .appendingPathExtension("mp4")
        core = RecordingWriterCore(
            outputURL: outputURL,
            includesSystemAudio: includesSystemAudio,
            includesMic: micSource != nil
        )
    }

    /// Seconds of recorded material so far: anchored at the first written
    /// frame and frozen while paused — the same timeline the file gets, so
    /// an elapsed display cannot drift from the saved duration.
    public var elapsed: TimeInterval { core.recordedElapsed(at: now()) }

    public func start() async throws {
        guard state == .idle else { throw RecordingError.invalidTransition }
        startedAt = Date()
        let core = core
        // Mic first: its viability must be settled before the writer (built
        // on the first video frame) decides whether to open a mic track.
        // A mic that won't start must not cost the user the whole recording.
        if let micSource {
            micSource.handler = { @Sendable buffer in core.appendMic(buffer) }
            do {
                try await micSource.start()
            } catch {
                core.disableMic()
            }
        }
        source.handler = { @Sendable buffer in core.append(buffer) }
        if includesSystemAudio {
            source.systemAudioHandler = { @Sendable buffer in core.appendSystemAudio(buffer) }
        }
        do {
            try await source.start()
        } catch {
            await micSource?.stop()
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
        await micSource?.stop()
        do {
            let summary = try await core.finish(at: now())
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
        await micSource?.stop()
        core.cancel()
        try? FileManager.default.removeItem(at: outputURL)
        state = .cancelled
    }
}

/// The off-main half: appends arrive on the sources' queues, so all writer
/// state lives behind one lock. The writer is created lazily from the first
/// VIDEO frame's dimensions; audio inputs are added in that same moment
/// (AVAssetWriter forbids adding inputs after startWriting), so audio that
/// arrives before the first frame is pre-roll and dropped. Video, system
/// audio, and mic share one SampleRetimer, so a pause subtracts the same
/// span from all three.
final class RecordingWriterCore: @unchecked Sendable {
    private let lock = NSLock()
    private let outputURL: URL
    private let includesSystemAudio: Bool
    private var includesMic: Bool
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var systemAudioInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?
    private var systemAudioFormat: CMFormatDescription?
    private var micFormat: CMFormatDescription?
    private var retimer = SampleRetimer()
    private var sessionStarted = false
    private var firstPTS: CMTime?
    private var lastPTS: CMTime?
    private var lastDuration: CMTime = .invalid
    private var frameCount = 0
    private var droppedFrames = 0

    init(outputURL: URL, includesSystemAudio: Bool = false, includesMic: Bool = false) {
        self.outputURL = outputURL
        self.includesSystemAudio = includesSystemAudio
        self.includesMic = includesMic
    }

    /// The mic failed to start; don't open a track that will never receive
    /// samples. Must be called before the first video frame builds the writer.
    func disableMic() {
        lock.lock()
        defer { lock.unlock() }
        guard writer == nil else { return }
        includesMic = false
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

    func appendSystemAudio(_ buffer: CMSampleBuffer) {
        appendAudio(buffer, to: \.systemAudioInput, cachingFormatTo: \.systemAudioFormat)
    }

    func appendMic(_ buffer: CMSampleBuffer) {
        appendAudio(buffer, to: \.micInput, cachingFormatTo: \.micFormat)
    }

    /// Audio path: the writer only exists once the first video frame lands,
    /// so audio arriving earlier is pre-roll (dropped) but its format is
    /// cached first, so the track is created with the right sample rate and
    /// channel count. Retiming preserves each buffer's per-sample timing,
    /// shifting only by the pause-adjusted offset.
    private func appendAudio(
        _ buffer: CMSampleBuffer,
        to input: ReferenceWritableKeyPath<RecordingWriterCore, AVAssetWriterInput?>,
        cachingFormatTo format: ReferenceWritableKeyPath<RecordingWriterCore, CMFormatDescription?>
    ) {
        lock.lock()
        defer { lock.unlock() }

        if self[keyPath: format] == nil {
            self[keyPath: format] = CMSampleBufferGetFormatDescription(buffer)
        }
        guard sessionStarted, let track = self[keyPath: input],
              let writer, writer.status == .writing else { return }
        guard let outPTS = retimer.retimed(buffer.presentationTimeStamp) else { return }
        guard track.isReadyForMoreMediaData,
              let retimed = retimeAudio(buffer, toStartAt: outPTS) else { return }
        _ = track.append(retimed)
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

    func finish(at time: CMTime) async throws -> (duration: TimeInterval, frameCount: Int) {
        let (finishingWriter, summary) = try prepareForFinish(at: time)
        await finishingWriter.finishWriting()
        guard finishingWriter.status == .completed else { throw RecordingError.writerFailed }
        return summary
    }

    /// The session ends at the retimed STOP time, not at the last frame:
    /// SCK only delivers frames when pixels change, so a static screen's
    /// last sample can be seconds old. endSession extends that final frame
    /// to the stop boundary — the file's duration equals the elapsed the
    /// menu displayed, by construction, and a static tail plays as a
    /// frozen frame instead of vanishing.
    private func prepareForFinish(at time: CMTime) throws -> (AVAssetWriter, (TimeInterval, Int)) {
        lock.lock()
        defer { lock.unlock() }
        guard let writer, let input, frameCount > 0, let firstPTS, let lastPTS else {
            throw RecordingError.noFramesCaptured
        }
        input.markAsFinished()
        systemAudioInput?.markAsFinished()
        micInput?.markAsFinished()
        var lastSampleEnd = lastPTS
        if lastDuration.isValid && lastDuration != .zero {
            lastSampleEnd = CMTimeAdd(lastSampleEnd, lastDuration)
        }
        // Never end before the last appended sample; that would truncate it.
        let end = CMTimeMaximum(retimer.outputPosition(for: time), lastSampleEnd)
        writer.endSession(atSourceTime: end)
        return (writer, (CMTimeGetSeconds(CMTimeSubtract(end, firstPTS)), frameCount))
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

        // Audio tracks are added here — before startWriting — or not at all.
        if includesSystemAudio {
            systemAudioInput = addAudioInput(to: newWriter, format: systemAudioFormat)
        }
        if includesMic {
            micInput = addAudioInput(to: newWriter, format: micFormat)
        }

        guard newWriter.startWriting() else { return }
        writer = newWriter
        input = newInput
    }

    private func addAudioInput(
        to writer: AVAssetWriter, format: CMFormatDescription?
    ) -> AVAssetWriterInput? {
        let input = AVAssetWriterInput(
            mediaType: .audio, outputSettings: aacSettings(from: format)
        )
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        return input
    }

    /// AAC target derived from the source stream when known — matching the
    /// source's sample rate and channel count avoids a needless resample and
    /// keeps mono mics mono. Falls back to 48 kHz stereo (SCK's native).
    private func aacSettings(from format: CMFormatDescription?) -> [String: Any] {
        var sampleRate = 48_000.0
        var channels = 2
        if let format,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
            if asbd.mSampleRate > 0 { sampleRate = asbd.mSampleRate }
            if asbd.mChannelsPerFrame > 0 { channels = Int(asbd.mChannelsPerFrame) }
        }
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
        ]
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

    /// Shifts every timing entry by (pts - originalPTS), preserving the
    /// per-sample durations an audio buffer carries. A single-timing retime
    /// (as used for video) would flatten that structure.
    private func retimeAudio(_ buffer: CMSampleBuffer, toStartAt pts: CMTime) -> CMSampleBuffer? {
        let offset = CMTimeSubtract(pts, buffer.presentationTimeStamp)
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(
            buffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count
        ) == noErr, count > 0 else { return nil }

        var timings = [CMSampleTimingInfo](
            repeating: CMSampleTimingInfo(), count: count
        )
        guard CMSampleBufferGetSampleTimingInfoArray(
            buffer, entryCount: count, arrayToFill: &timings, entriesNeededOut: &count
        ) == noErr else { return nil }

        for i in timings.indices {
            if timings[i].presentationTimeStamp.isValid {
                timings[i].presentationTimeStamp =
                    CMTimeAdd(timings[i].presentationTimeStamp, offset)
            }
            if timings[i].decodeTimeStamp.isValid {
                timings[i].decodeTimeStamp = CMTimeAdd(timings[i].decodeTimeStamp, offset)
            }
        }

        var retimed: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: buffer,
            sampleTimingEntryCount: timings.count,
            sampleTimingArray: &timings,
            sampleBufferOut: &retimed
        )
        return retimed
    }
}
