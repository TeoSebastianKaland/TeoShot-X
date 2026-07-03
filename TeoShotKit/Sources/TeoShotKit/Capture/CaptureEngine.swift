import Observation

public enum CaptureEngineError: Error, Equatable, Sendable {
    /// A capture was requested while another was still running. Captures are
    /// user-triggered one-at-a-time actions; overlap is a double-fire, not a
    /// queueing need.
    case captureAlreadyInProgress
}

/// Single entry point for taking captures. Every capture — menu, hotkey,
/// or future capture bar — passes through here, so downstream delivery
/// (Quick Access Overlay, history) has one place to attach.
@Observable @MainActor
public final class CaptureEngine {
    public private(set) var isCapturing = false

    public init() {}

    public func perform(_ capturer: some Capturable) async throws -> CaptureResult {
        guard !isCapturing else { throw CaptureEngineError.captureAlreadyInProgress }
        isCapturing = true
        defer { isCapturing = false }
        return try await capturer.capture()
    }
}
