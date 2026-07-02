import CoreGraphics

/// Abstraction over the Screen Recording TCC check so PermissionsModel
/// is unit-testable without touching the real TCC database.
public protocol ScreenRecordingPermissionChecking: Sendable {
    /// Non-prompting check of the current grant.
    func isGranted() -> Bool
    /// Triggers the one-time system prompt if the app has never asked;
    /// returns the current grant either way.
    func requestAccess() -> Bool
}

/// Production checker backed by the CoreGraphics TCC preflight/request calls.
public struct SystemScreenRecordingChecker: ScreenRecordingPermissionChecking {
    public init() {}

    public func isGranted() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    public func requestAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }
}
