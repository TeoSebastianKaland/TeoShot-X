import CoreMedia

/// Feeds screen sample buffers into a RecordingSession. The production
/// implementation wraps SCStream; tests push synthesized buffers, so the
/// whole session pipeline runs without ScreenCaptureKit or permissions.
/// Sendable because the session hands the reference across actors; set
/// `handler` before start() and treat it as frozen from then on.
public protocol FrameSource: AnyObject, Sendable {
    /// Set by the session before start(); called on the source's queue.
    var handler: (@Sendable (CMSampleBuffer) -> Void)? { get set }
    func start() async throws
    func stop() async
}
