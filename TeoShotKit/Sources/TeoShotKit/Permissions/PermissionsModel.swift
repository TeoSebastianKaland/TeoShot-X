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
    private let requester: (any ScreenRecordingRequesting)?

    public init(
        checker: any ScreenRecordingPermissionChecking = SystemScreenRecordingChecker(),
        prober: (any ScreenRecordingProbing)? = ChildProcessScreenRecordingProber(),
        requester: (any ScreenRecordingRequesting)? = SCKScreenRecordingRequester()
    ) {
        self.checker = checker
        self.prober = prober
        self.requester = requester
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

    /// Requests access and updates state with the result. Two stages:
    /// the legacy CG request (classic prompt path), then — because that
    /// alone doesn't re-register the app in the Screen Recording pane
    /// after a TCC reset — a genuine ScreenCaptureKit attempt, which
    /// registers the entry and prompts when unauthorized.
    @discardableResult
    public func requestScreenRecordingAccess() async -> Bool {
        var granted = checker.requestAccess()
        if !granted, let requester {
            granted = await requester.attemptCaptureAccess()
        }
        screenRecordingGranted = granted
        return granted
    }
}
