import CoreMedia

/// Feeds screen sample buffers into a RecordingSession. The production
/// implementation wraps SCStream; tests push synthesized buffers, so the
/// whole session pipeline runs without ScreenCaptureKit or permissions.
/// Sendable because the session hands the reference across actors; set the
/// handlers before start() and treat them as frozen from then on.
public protocol FrameSource: AnyObject, Sendable {
    /// Set by the session before start(); called on the source's queue.
    var handler: (@Sendable (CMSampleBuffer) -> Void)? { get set }
    /// System (application) audio, when the source captures it. Same clock
    /// as the video handler; left unset means no system-audio track.
    var systemAudioHandler: (@Sendable (CMSampleBuffer) -> Void)? { get set }
    func start() async throws
    func stop() async
}

/// A microphone tap delivering audio sample buffers into a recording. Kept
/// separate from FrameSource because the mic is its own capture subsystem
/// (AVCapture) with its own permission, orthogonal to the screen stream.
public protocol MicrophoneSource: AnyObject, Sendable {
    var handler: (@Sendable (CMSampleBuffer) -> Void)? { get set }
    func start() async throws
    func stop() async
}
