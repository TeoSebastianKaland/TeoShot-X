/// One capture strategy (area, window, fullscreen, …). Implementations are
/// configured at init and own all ScreenCaptureKit contact; UI code only
/// ever goes through CaptureEngine.
public protocol Capturable: Sendable {
    var kind: CaptureKind { get }
    func capture() async throws -> CaptureResult
}

public enum CaptureError: Error, Equatable, Sendable {
    /// No display matched the capture request (disconnected mid-flight, or
    /// SCShareableContent returned an empty display list).
    case noDisplayFound
    /// The picked window closed between pick and capture.
    case windowNotFound
    /// A frozen-area selection fell entirely outside the backdrop bitmap.
    case invalidCropRect
}
