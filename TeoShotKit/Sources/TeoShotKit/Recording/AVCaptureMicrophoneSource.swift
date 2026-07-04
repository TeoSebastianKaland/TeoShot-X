@preconcurrency import AVFoundation
import CoreMedia
import Foundation

public enum MicrophoneError: Error, Equatable, Sendable {
    case noDevice
    case notAuthorized
    case configurationFailed
}

/// Microphone authorization, kept apart from the Screen Recording grant:
/// it is a distinct TCC domain, prompted the first time a recording asks
/// for the mic.
public enum MicrophonePermission {
    public static var isAuthorized: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    public static var isDenied: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        return status == .denied || status == .restricted
    }

    /// Triggers the one-time system prompt when status is undetermined;
    /// resolves immediately with the standing answer otherwise.
    public static func request() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }
}

/// The production MicrophoneSource: an AVCaptureSession tapping the default
/// audio input. Buffers are converted from the capture clock onto the host
/// clock so they share the screen stream's timeline — otherwise the two
/// clocks' differing epochs would push every mic sample outside the movie's
/// session window and yield an empty track.
/// @unchecked: all AVCapture state is confined to `sessionQueue`.
public final class AVCaptureMicrophoneSource: NSObject, MicrophoneSource,
    AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    public var handler: (@Sendable (CMSampleBuffer) -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let sessionQueue = DispatchQueue(label: "com.teokaland.TeoShotX.recording.mic")
    private let hostClock = CMClockGetHostTimeClock()

    public override init() { super.init() }

    public func start() async throws {
        guard MicrophonePermission.isAuthorized else { throw MicrophoneError.notAuthorized }
        guard let device = AVCaptureDevice.default(for: .audio) else {
            throw MicrophoneError.noDevice
        }
        let input = try AVCaptureDeviceInput(device: device)

        session.beginConfiguration()
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw MicrophoneError.configurationFailed
        }
        session.addInput(input)
        output.setSampleBufferDelegate(self, queue: sessionQueue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw MicrophoneError.configurationFailed
        }
        session.addOutput(output)
        session.commitConfiguration()

        await withCheckedContinuation { continuation in
            sessionQueue.async { [self] in
                session.startRunning()
                continuation.resume()
            }
        }
    }

    public func stop() async {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [self] in
                if session.isRunning { session.stopRunning() }
                continuation.resume()
            }
        }
    }

    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard sampleBuffer.isValid, let handler else { return }
        handler(convertedToHostClock(sampleBuffer) ?? sampleBuffer)
    }

    /// Rebases the buffer's timestamps from the capture session's clock onto
    /// the host clock. A no-op when the session already runs on the host
    /// clock (the common macOS case).
    private func convertedToHostClock(_ buffer: CMSampleBuffer) -> CMSampleBuffer? {
        guard let sourceClock = session.synchronizationClock, sourceClock !== hostClock else {
            return buffer
        }
        let sourcePTS = buffer.presentationTimeStamp
        let hostPTS = CMSyncConvertTime(sourcePTS, from: sourceClock, to: hostClock)
        let offset = CMTimeSubtract(hostPTS, sourcePTS)

        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(
            buffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count
        ) == noErr, count > 0 else { return nil }
        var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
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
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: buffer,
            sampleTimingEntryCount: timings.count,
            sampleTimingArray: &timings,
            sampleBufferOut: &out
        )
        return out
    }
}
