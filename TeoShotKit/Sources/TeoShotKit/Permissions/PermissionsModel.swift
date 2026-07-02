import Observation

/// Observable source of truth for permission state. UI reads
/// `screenRecordingGranted` to gate capture actions.
///
/// Two read paths, deliberately:
/// - init: synchronous preflight via `checker` — accurate at process launch.
/// - `refreshEffectiveGrant()`: async child-process probe — the only way to
///   see a grant/revocation made in System Settings *while the app runs*
///   (in-process preflight is frozen at launch; see ScreenRecordingProber).
@Observable @MainActor
public final class PermissionsModel {
    public private(set) var screenRecordingGranted: Bool

    private let checker: any ScreenRecordingPermissionChecking
    private let prober: (any ScreenRecordingProbing)?

    public init(
        checker: any ScreenRecordingPermissionChecking = SystemScreenRecordingChecker(),
        prober: (any ScreenRecordingProbing)? = ChildProcessScreenRecordingProber()
    ) {
        self.checker = checker
        self.prober = prober
        self.screenRecordingGranted = checker.isGranted()
    }

    /// Re-reads the grant from the TCC database via the probe. Called on
    /// menu open, app activation, and the onboarding window's poll.
    public func refreshEffectiveGrant() async {
        if let prober {
            screenRecordingGranted = await prober.effectiveGrant()
        } else {
            screenRecordingGranted = checker.isGranted()
        }
    }

    /// Requests access (shows the system prompt at most once per TCC reset)
    /// and updates state with the result.
    @discardableResult
    public func requestScreenRecordingAccess() -> Bool {
        screenRecordingGranted = checker.requestAccess()
        return screenRecordingGranted
    }
}
