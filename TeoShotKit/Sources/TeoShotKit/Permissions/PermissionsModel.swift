import Observation

/// Observable source of truth for permission state. UI reads
/// `screenRecordingGranted` to gate capture actions; `refresh()` is called
/// on app activation, menu open, and while the onboarding window polls.
@Observable @MainActor
public final class PermissionsModel {
    public private(set) var screenRecordingGranted: Bool

    private let checker: any ScreenRecordingPermissionChecking

    public init(checker: any ScreenRecordingPermissionChecking = SystemScreenRecordingChecker()) {
        self.checker = checker
        self.screenRecordingGranted = checker.isGranted()
    }

    /// Re-reads the grant without prompting. Cheap; safe to poll.
    public func refresh() {
        screenRecordingGranted = checker.isGranted()
    }

    /// Requests access (shows the system prompt at most once per TCC reset)
    /// and updates state with the result.
    @discardableResult
    public func requestScreenRecordingAccess() -> Bool {
        screenRecordingGranted = checker.requestAccess()
        return screenRecordingGranted
    }
}
