import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import TeoShotKit

// MARK: - Retimer

struct SampleRetimerTests {
    private func t(_ seconds: Double, timescale: CMTimeScale = 600) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: timescale)
    }

    @Test func passesThroughUnpaused() {
        var retimer = SampleRetimer()
        #expect(retimer.retimed(t(0)) == t(0))
        #expect(retimer.retimed(t(1.5)) == t(1.5))
    }

    @Test func dropsWhilePausedAndClosesGapExactly() {
        var retimer = SampleRetimer()
        #expect(retimer.retimed(t(2.0)) == t(2.0))

        retimer.pause(at: t(2.5))
        #expect(retimer.retimed(t(3.0)) == nil)
        #expect(retimer.isPaused)

        retimer.resume(at: t(5.5)) // 3s paused
        #expect(retimer.retimed(t(6.0)) == t(3.0))
        #expect(retimer.retimed(t(7.25)) == t(4.25))
    }

    @Test func accumulatesAcrossMultiplePauses() {
        var retimer = SampleRetimer()
        retimer.pause(at: t(1)); retimer.resume(at: t(2))   // +1s
        retimer.pause(at: t(4)); retimer.resume(at: t(4.5)) // +0.5s
        #expect(retimer.retimed(t(5)) == t(3.5))
    }

    @Test func redundantTransitionsAreIgnored() {
        var retimer = SampleRetimer()
        retimer.resume(at: t(1)) // not paused: no-op
        retimer.pause(at: t(2))
        retimer.pause(at: t(3)) // already paused: first boundary wins
        retimer.resume(at: t(4)) // 2s gap
        #expect(retimer.retimed(t(6)) == t(4))
    }

    @Test func outputPositionFreezesWhilePausedWithoutConsuming() {
        var retimer = SampleRetimer()
        #expect(retimer.outputPosition(for: t(2)) == t(2))

        retimer.pause(at: t(2.5))
        #expect(retimer.outputPosition(for: t(4)) == t(2.5), "frozen at the pause boundary")

        retimer.resume(at: t(5.5)) // 3s gap
        #expect(retimer.outputPosition(for: t(6)) == t(3))
        #expect(retimer.retimed(t(6)) == t(3), "peeks must not disturb sample retiming")
    }

    @Test func worksAtAudioTimescales() {
        var retimer = SampleRetimer()
        retimer.pause(at: CMTime(value: 44100, timescale: 44100))  // 1.0s
        retimer.resume(at: CMTime(value: 88200, timescale: 44100)) // 2.0s → 1s gap
        let out = retimer.retimed(CMTime(value: 132_300, timescale: 44100)) // 3.0s
        #expect(out != nil && CMTimeGetSeconds(out!) == 2.0)
    }
}

// MARK: - Fake source + frame synthesis

final class FakeFrameSource: FrameSource, @unchecked Sendable {
    var handler: (@Sendable (CMSampleBuffer) -> Void)?
    var systemAudioHandler: (@Sendable (CMSampleBuffer) -> Void)?
    var startError: Error?
    private(set) var started = false
    private(set) var stopped = false

    func start() async throws {
        if let startError { throw startError }
        started = true
    }

    func stop() async {
        stopped = true
    }

    func push(_ buffer: CMSampleBuffer) {
        handler?(buffer)
    }

    func pushSystemAudio(_ buffer: CMSampleBuffer) {
        systemAudioHandler?(buffer)
    }
}

final class FakeMicSource: MicrophoneSource, @unchecked Sendable {
    var handler: (@Sendable (CMSampleBuffer) -> Void)?
    var startError: Error?
    private(set) var started = false
    private(set) var stopped = false

    func start() async throws {
        if let startError { throw startError }
        started = true
    }

    func stop() async { stopped = true }

    func push(_ buffer: CMSampleBuffer) {
        handler?(buffer)
    }
}

/// A non-silent LPCM audio buffer: a 440 Hz tone so a decoded RMS check can
/// tell a real track from an empty one. `startSampleIndex` keeps the tone
/// phase-continuous across buffers.
func makeAudioFrame(
    at seconds: Double,
    sampleRate: Double = 44_100,
    channels: UInt32 = 2,
    frames: Int = 1024,
    startSampleIndex: Int = 0
) -> CMSampleBuffer {
    var asbd = AudioStreamBasicDescription(
        mSampleRate: sampleRate,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 2 * channels,
        mFramesPerPacket: 1,
        mBytesPerFrame: 2 * channels,
        mChannelsPerFrame: channels,
        mBitsPerChannel: 16,
        mReserved: 0
    )
    var format: CMFormatDescription?
    CMAudioFormatDescriptionCreate(
        allocator: kCFAllocatorDefault, asbd: &asbd,
        layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
        extensions: nil, formatDescriptionOut: &format
    )

    let bytesPerFrame = Int(2 * channels)
    var samples = [Int16](repeating: 0, count: frames * Int(channels))
    for f in 0..<frames {
        let t = Double(startSampleIndex + f) / sampleRate
        let value = Int16(sin(2 * .pi * 440 * t) * 8000)
        for c in 0..<Int(channels) { samples[f * Int(channels) + c] = value }
    }

    let byteCount = frames * bytesPerFrame
    var blockBuffer: CMBlockBuffer?
    CMBlockBufferCreateWithMemoryBlock(
        allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
        blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
        offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &blockBuffer
    )
    CMBlockBufferAssureBlockMemory(blockBuffer!)
    samples.withUnsafeBytes { raw in
        _ = CMBlockBufferReplaceDataBytes(
            with: raw.baseAddress!, blockBuffer: blockBuffer!,
            offsetIntoDestination: 0, dataLength: byteCount
        )
    }

    var timing = CMSampleTimingInfo(
        duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
        presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: CMTimeScale(sampleRate)),
        decodeTimeStamp: .invalid
    )
    var sampleSize = bytesPerFrame
    var sampleBuffer: CMSampleBuffer?
    CMSampleBufferCreateReady(
        allocator: kCFAllocatorDefault, dataBuffer: blockBuffer,
        formatDescription: format, sampleCount: frames,
        sampleTimingEntryCount: 1, sampleTimingArray: &timing,
        sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize,
        sampleBufferOut: &sampleBuffer
    )
    return sampleBuffer!
}

/// Peak absolute sample of a movie's first audio track, decoded to Float.
/// > 0 means the track carries signal, not silence.
func audioPeak(url: URL, trackIndex: Int = 0) async throws -> Float {
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    guard trackIndex < tracks.count else { return 0 }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(
        track: tracks[trackIndex],
        outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ]
    )
    reader.add(output)
    reader.startReading()
    var peak: Float = 0
    while let buffer = output.copyNextSampleBuffer() {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
        var length = 0
        var pointer: UnsafeMutablePointer<Int8>?
        CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil,
                                    totalLengthOut: &length, dataPointerOut: &pointer)
        if let pointer {
            pointer.withMemoryRebound(to: Float.self, capacity: length / 4) { floats in
                for i in 0..<(length / 4) { peak = max(peak, abs(floats[i])) }
            }
        }
    }
    return peak
}

/// A deterministic "busy" frame: per-frame varying stripes so the encoder
/// has real entropy to flush to disk.
func makeVideoFrame(
    index: Int, at seconds: Double, width: Int = 320, height: Int = 200
) -> CMSampleBuffer {
    var pixelBuffer: CVPixelBuffer?
    CVPixelBufferCreate(
        kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixelBuffer
    )
    let pb = pixelBuffer!
    CVPixelBufferLockBaseAddress(pb, [])
    let base = CVPixelBufferGetBaseAddress(pb)!
    let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
    for row in 0..<height {
        let value = UInt8((row * 7 + index * 31) % 251)
        memset(base + row * bytesPerRow, Int32(value), bytesPerRow)
    }
    CVPixelBufferUnlockBaseAddress(pb, [])

    var format: CMVideoFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(
        allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &format
    )
    var timing = CMSampleTimingInfo(
        duration: CMTime(value: 1, timescale: 30),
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

// MARK: - Session

@MainActor
struct RecordingSessionTests {
    private func makeSession(
        source: FakeFrameSource, clock: (@Sendable () -> CMTime)? = nil
    ) -> RecordingSession {
        RecordingSession(
            source: source,
            now: clock ?? { CMClockGetTime(CMClockGetHostTimeClock()) }
        )
    }

    @Test func illegalTransitionsAreRejected() async throws {
        let source = FakeFrameSource()
        let session = makeSession(source: source)

        await #expect(throws: RecordingError.invalidTransition) { try session.pause() }
        await #expect(throws: RecordingError.invalidTransition) { try session.resume() }
        await #expect(throws: RecordingError.invalidTransition) { _ = try await session.stop() }

        try await session.start()
        #expect(session.state == .recording)
        await #expect(throws: RecordingError.invalidTransition) { try await session.start() }
        await #expect(throws: RecordingError.invalidTransition) { try session.resume() }

        try session.pause()
        #expect(session.state == .paused)
        await #expect(throws: RecordingError.invalidTransition) { try session.pause() }

        await session.discard()
        #expect(session.state == .cancelled)
    }

    @Test func producesAPlayableFileFromFakeFrames() async throws {
        let source = FakeFrameSource()
        let clockBox = ClockBox()
        let session = makeSession(source: source, clock: { clockBox.now })
        try await session.start()

        for index in 0..<30 {
            source.push(makeVideoFrame(index: index, at: Double(index) / 30))
        }
        clockBox.now = CMTime(seconds: 1.0, preferredTimescale: 600)
        let result = try await session.stop()
        defer { try? FileManager.default.removeItem(at: result.url) }

        #expect(session.state == .finished)
        #expect(result.frameCount == 30)
        #expect(abs(result.duration - 1.0) < 0.05)

        let asset = AVURLAsset(url: result.url)
        let duration = try await asset.load(.duration)
        #expect(abs(CMTimeGetSeconds(duration) - 1.0) < 0.2)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        #expect(tracks.count == 1)
        let size = try await tracks[0].load(.naturalSize)
        #expect(size == CGSize(width: 320, height: 200))
        #expect(try await tracks[0].load(.isPlayable))
    }

    @Test func pauseClosesTheGapInTheFile() async throws {
        let source = FakeFrameSource()
        // A controllable clock so pause/resume boundaries are exact.
        let clockBox = ClockBox()
        let session = makeSession(source: source, clock: { clockBox.now })
        try await session.start()

        for index in 0..<15 {
            source.push(makeVideoFrame(index: index, at: Double(index) / 30))
        }
        clockBox.now = CMTime(seconds: 0.5, preferredTimescale: 600)
        try session.pause()
        // Frames during the pause are dropped.
        source.push(makeVideoFrame(index: 99, at: 1.7))
        clockBox.now = CMTime(seconds: 2.5, preferredTimescale: 600) // 2s paused
        try session.resume()
        for index in 0..<15 {
            source.push(makeVideoFrame(index: index, at: 2.5 + Double(index) / 30))
        }

        let result = try await session.stop()
        defer { try? FileManager.default.removeItem(at: result.url) }

        #expect(result.frameCount == 30)
        #expect(abs(result.duration - 1.0) < 0.05, "2s pause must not appear in the timeline")
        let asset = AVURLAsset(url: result.url)
        let duration = try await asset.load(.duration)
        #expect(abs(CMTimeGetSeconds(duration) - 1.0) < 0.2)
    }

    @Test func elapsedAnchorsAtFirstFrameAndFreezesOnPause() async throws {
        let source = FakeFrameSource()
        let clockBox = ClockBox()
        let session = makeSession(source: source, clock: { clockBox.now })
        try await session.start()

        // Nothing recorded until the first frame lands.
        clockBox.now = CMTime(seconds: 0.2, preferredTimescale: 600)
        #expect(session.elapsed == 0)

        // The first frame anchors the timeline at its PTS.
        source.push(makeVideoFrame(index: 0, at: 0.2))
        clockBox.now = CMTime(seconds: 1.2, preferredTimescale: 600)
        #expect(abs(session.elapsed - 1.0) < 0.001)

        // Pause freezes the display while the clock runs on.
        try session.pause()
        clockBox.now = CMTime(seconds: 9.2, preferredTimescale: 600)
        #expect(abs(session.elapsed - 1.0) < 0.001)

        // Resume continues from the frozen offset, not from wall clock.
        try session.resume() // 8s paused
        clockBox.now = CMTime(seconds: 9.7, preferredTimescale: 600)
        #expect(abs(session.elapsed - 1.5) < 0.001)

        await session.discard()
    }

    @Test func elapsedAtStopMatchesResultDuration() async throws {
        let source = FakeFrameSource()
        let clockBox = ClockBox()
        let session = makeSession(source: source, clock: { clockBox.now })
        try await session.start()

        for index in 0..<15 {
            source.push(makeVideoFrame(index: index, at: Double(index) / 30))
        }
        clockBox.now = CMTime(seconds: 0.5, preferredTimescale: 600)
        try session.pause()
        clockBox.now = CMTime(seconds: 2.5, preferredTimescale: 600) // 2s paused
        try session.resume()
        for index in 0..<15 {
            source.push(makeVideoFrame(index: index, at: 2.5 + Double(index) / 30))
        }
        clockBox.now = CMTime(seconds: 3.0, preferredTimescale: 600)

        let displayed = session.elapsed
        let result = try await session.stop()
        defer { try? FileManager.default.removeItem(at: result.url) }

        #expect(abs(displayed - result.duration) < 1.0 / 30,
                "menu timer and file must share one timeline")
    }

    @Test func systemAudioAddsANonSilentTrack() async throws {
        let source = FakeFrameSource()
        let clockBox = ClockBox()
        let session = RecordingSession(
            source: source, includesSystemAudio: true, now: { clockBox.now }
        )
        try await session.start()

        var audioIndex = 0
        for i in 0..<30 {
            source.push(makeVideoFrame(index: i, at: Double(i) / 30))
            if i % 3 == 0 {
                source.pushSystemAudio(makeAudioFrame(
                    at: Double(i) / 30, frames: 4410, startSampleIndex: audioIndex
                ))
                audioIndex += 4410
            }
        }
        clockBox.now = CMTime(seconds: 1.0, preferredTimescale: 600)
        let result = try await session.stop()
        defer { try? FileManager.default.removeItem(at: result.url) }

        let asset = AVURLAsset(url: result.url)
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
        #expect(try await audioPeak(url: result.url) > 0.01,
                "system audio track must carry signal, not silence")
    }

    @Test func micAddsASecondAudioTrack() async throws {
        let source = FakeFrameSource()
        let mic = FakeMicSource()
        let clockBox = ClockBox()
        let session = RecordingSession(
            source: source, includesSystemAudio: true, micSource: mic, now: { clockBox.now }
        )
        try await session.start()
        #expect(mic.started)

        var sysIndex = 0
        var micIndex = 0
        for i in 0..<30 {
            source.push(makeVideoFrame(index: i, at: Double(i) / 30))
            if i % 3 == 0 {
                source.pushSystemAudio(makeAudioFrame(
                    at: Double(i) / 30, frames: 4410, startSampleIndex: sysIndex
                ))
                sysIndex += 4410
                mic.push(makeAudioFrame(
                    at: Double(i) / 30, sampleRate: 48_000, channels: 1,
                    frames: 4800, startSampleIndex: micIndex
                ))
                micIndex += 4800
            }
        }
        clockBox.now = CMTime(seconds: 1.0, preferredTimescale: 600)
        let result = try await session.stop()
        defer { try? FileManager.default.removeItem(at: result.url) }

        let asset = AVURLAsset(url: result.url)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 2)
        #expect(try await audioPeak(url: result.url, trackIndex: 0) > 0.01)
        #expect(try await audioPeak(url: result.url, trackIndex: 1) > 0.01)
    }

    @Test func audioTrackOmitsThePausedSpan() async throws {
        let source = FakeFrameSource()
        let clock = ClockBox()
        let session = RecordingSession(
            source: source, includesSystemAudio: true, now: { clock.now }
        )
        try await session.start()

        var ai = 0
        func pushSegment(startingAt base: Double) {
            for i in 0..<15 {
                source.push(makeVideoFrame(index: i, at: base + Double(i) / 30))
                if i % 3 == 0 {
                    source.pushSystemAudio(makeAudioFrame(
                        at: base + Double(i) / 30, frames: 4410, startSampleIndex: ai
                    ))
                    ai += 4410
                }
            }
        }

        pushSegment(startingAt: 0)
        clock.now = CMTime(seconds: 0.5, preferredTimescale: 600)
        try session.pause()
        // Audio arriving during the pause must be dropped, not stored.
        source.pushSystemAudio(makeAudioFrame(at: 1.5, frames: 4410, startSampleIndex: ai))
        ai += 4410
        clock.now = CMTime(seconds: 2.5, preferredTimescale: 600) // 2s paused
        try session.resume()
        pushSegment(startingAt: 2.5)

        let result = try await session.stop()
        defer { try? FileManager.default.removeItem(at: result.url) }

        #expect(abs(result.duration - 1.0) < 0.05)
        let asset = AVURLAsset(url: result.url)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        #expect(audio.count == 1)
        let audioDuration = CMTimeGetSeconds(try await audio[0].load(.timeRange).duration)
        #expect(audioDuration < 1.5, "the 2s pause must not appear in the audio track")
        #expect(try await audioPeak(url: result.url) > 0.01)
    }

    @Test func micThatFailsToStartLeavesNoMicTrack() async throws {
        let source = FakeFrameSource()
        let mic = FakeMicSource()
        mic.startError = MicrophoneError.notAuthorized
        let clockBox = ClockBox()
        let session = RecordingSession(
            source: source, includesSystemAudio: true, micSource: mic, now: { clockBox.now }
        )

        // A mic that can't start must not fail the whole recording.
        try await session.start()

        var audioIndex = 0
        for i in 0..<30 {
            source.push(makeVideoFrame(index: i, at: Double(i) / 30))
            if i % 3 == 0 {
                source.pushSystemAudio(makeAudioFrame(
                    at: Double(i) / 30, frames: 4410, startSampleIndex: audioIndex
                ))
                audioIndex += 4410
            }
        }
        clockBox.now = CMTime(seconds: 1.0, preferredTimescale: 600)
        let result = try await session.stop()
        defer { try? FileManager.default.removeItem(at: result.url) }

        let asset = AVURLAsset(url: result.url)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1,
                "a failed mic must leave only the system-audio track, not an empty one")
    }

    @Test func staticContentExtendsToStopTime() async throws {
        // SCK stops delivering frames when nothing on screen changes. The
        // file must still span until stop — a frozen tail, not a missing
        // one — and match the elapsed the menu displayed. (Regression: the
        // elapsed/duration assert crashed on static-content recordings.)
        let source = FakeFrameSource()
        let clockBox = ClockBox()
        let session = makeSession(source: source, clock: { clockBox.now })
        try await session.start()

        for index in 0..<3 {
            source.push(makeVideoFrame(index: index, at: Double(index) / 30))
        }
        // Screen goes static: no more frames, clock runs 5s.
        clockBox.now = CMTime(seconds: 5.0, preferredTimescale: 600)
        let displayed = session.elapsed
        let result = try await session.stop()
        defer { try? FileManager.default.removeItem(at: result.url) }

        #expect(abs(result.duration - 5.0) < 0.05)
        #expect(abs(displayed - result.duration) < 1.0 / 30)
        let asset = AVURLAsset(url: result.url)
        let duration = try await asset.load(.duration)
        #expect(abs(CMTimeGetSeconds(duration) - 5.0) < 0.2,
                "the movie itself must span the static tail")
    }

    @Test func fileGrowsOnDiskDuringTheSession() async throws {
        let source = FakeFrameSource()
        let clockBox = ClockBox()
        let session = makeSession(source: source, clock: { clockBox.now })
        try await session.start()

        func fileSize() -> Int {
            (try? FileManager.default.attributesOfItem(atPath: session.outputURL.path)[.size] as? Int)
                .flatMap { $0 } ?? 0
        }

        for index in 0..<90 {
            source.push(makeVideoFrame(index: index, at: Double(index) / 30, width: 640, height: 400))
        }
        // Give the encoder a moment to flush; poll rather than guess.
        var midSize = 0
        for _ in 0..<40 where midSize == 0 {
            try await Task.sleep(for: .milliseconds(50))
            midSize = fileSize()
        }
        #expect(midSize > 0, "writer must be flushing to disk mid-session")

        for index in 90..<180 {
            source.push(makeVideoFrame(index: index, at: Double(index) / 30, width: 640, height: 400))
        }
        clockBox.now = CMTime(seconds: 6.0, preferredTimescale: 600)
        let result = try await session.stop()
        defer { try? FileManager.default.removeItem(at: result.url) }
        #expect(fileSize() > midSize, "more frames must mean more bytes")
    }

    @Test func discardStopsSourceAndDeletesTempFile() async throws {
        let source = FakeFrameSource()
        let session = makeSession(source: source)
        try await session.start()
        for index in 0..<10 {
            source.push(makeVideoFrame(index: index, at: Double(index) / 30))
        }

        await session.discard()

        #expect(session.state == .cancelled)
        #expect(source.stopped)
        #expect(!FileManager.default.fileExists(atPath: session.outputURL.path))
    }

    @Test func stopWithNoFramesFails() async throws {
        let source = FakeFrameSource()
        let session = makeSession(source: source)
        try await session.start()
        await #expect(throws: RecordingError.noFramesCaptured) {
            _ = try await session.stop()
        }
    }
}

final class ClockBox: @unchecked Sendable {
    var now: CMTime = .zero
}
