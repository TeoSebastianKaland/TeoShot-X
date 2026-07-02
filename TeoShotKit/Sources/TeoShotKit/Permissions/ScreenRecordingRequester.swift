import ScreenCaptureKit

/// A real capture-access attempt. `CGRequestScreenCaptureAccess()` alone does
/// not (re-)register the app in System Settings' Screen Recording list after
/// a TCC reset — macOS only adds the entry when the app actually tries to
/// capture. An SCShareableContent query is the lightest genuine attempt: it
/// registers the app in the pane and shows the system prompt when
/// unauthorized.
public protocol ScreenRecordingRequesting: Sendable {
    /// Returns true if capture access is currently authorized.
    func attemptCaptureAccess() async -> Bool
}

public struct SCKScreenRecordingRequester: ScreenRecordingRequesting {
    public init() {}

    public func attemptCaptureAccess() async -> Bool {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
            return true
        } catch {
            return false
        }
    }
}
