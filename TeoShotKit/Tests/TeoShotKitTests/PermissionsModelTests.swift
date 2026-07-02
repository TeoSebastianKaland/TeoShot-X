import Testing
@testable import TeoShotKit

/// Mutable TCC state shared with the model under test. `launchGrant` is what
/// the in-process preflight saw at launch (frozen); `dbGrant` is the live
/// database value only a fresh probe can see.
private final class FakeTCC: @unchecked Sendable {
    var launchGrant = false
    var dbGrant = false
    var grantOnRequest = false
}

private struct FakeChecker: ScreenRecordingPermissionChecking {
    let tcc: FakeTCC

    func isGranted() -> Bool { tcc.launchGrant }

    func requestAccess() -> Bool {
        if tcc.grantOnRequest {
            tcc.launchGrant = true
            tcc.dbGrant = true
        }
        return tcc.launchGrant
    }
}

private struct FakeProber: ScreenRecordingProbing {
    let tcc: FakeTCC
    func effectiveGrant() async -> Bool { tcc.dbGrant }
}

/// Models the SCK capture attempt: registers/grants when the fake TCC is
/// configured to grant on a real attempt.
private struct FakeRequester: ScreenRecordingRequesting {
    let tcc: FakeTCC
    let grantOnAttempt: Bool

    func attemptCaptureAccess() async -> Bool {
        if grantOnAttempt {
            tcc.dbGrant = true
            return true
        }
        return tcc.dbGrant
    }
}

@MainActor
struct PermissionsModelTests {
    private func makeModel(_ tcc: FakeTCC, grantOnAttempt: Bool = false) -> PermissionsModel {
        PermissionsModel(
            checker: FakeChecker(tcc: tcc),
            prober: FakeProber(tcc: tcc),
            requester: FakeRequester(tcc: tcc, grantOnAttempt: grantOnAttempt)
        )
    }

    @Test func initialStateReflectsLaunchPreflight() {
        let tcc = FakeTCC()
        tcc.launchGrant = true
        #expect(makeModel(tcc).screenRecordingGranted)
    }

    @Test func probeDetectsGrantInvisibleToLaunchPreflight() async {
        let tcc = FakeTCC()
        let model = makeModel(tcc)
        #expect(!model.screenRecordingGranted)

        tcc.dbGrant = true // user toggles System Settings while app runs
        await model.refreshEffectiveGrant()
        #expect(model.screenRecordingGranted)
    }

    @Test func probeDetectsRevocationInvisibleToLaunchPreflight() async {
        let tcc = FakeTCC()
        tcc.launchGrant = true
        tcc.dbGrant = true
        let model = makeModel(tcc)

        tcc.dbGrant = false // tccutil reset while app runs
        await model.refreshEffectiveGrant()
        #expect(!model.screenRecordingGranted)
    }

    @Test func missingProberFallsBackToPreflight() async {
        let tcc = FakeTCC()
        let model = PermissionsModel(
            checker: FakeChecker(tcc: tcc), prober: nil, requester: nil)

        tcc.launchGrant = true
        await model.refreshEffectiveGrant()
        #expect(model.screenRecordingGranted)
    }

    @Test func requestUpdatesStateOnGrant() async {
        let tcc = FakeTCC()
        tcc.grantOnRequest = true
        let model = makeModel(tcc)

        #expect(await model.requestScreenRecordingAccess())
        #expect(model.screenRecordingGranted)
    }

    @Test func requestFallsBackToCaptureAttemptWhenCGRequestRefuses() async {
        // CG request refused (post-reset it no longer re-registers),
        // but the genuine SCK attempt registers and gets the grant.
        let tcc = FakeTCC()
        let model = makeModel(tcc, grantOnAttempt: true)

        #expect(await model.requestScreenRecordingAccess())
        #expect(model.screenRecordingGranted)
    }

    @Test func requestLeavesStateDeniedWhenBothStagesRefuse() async {
        let tcc = FakeTCC()
        let model = makeModel(tcc)

        #expect(!(await model.requestScreenRecordingAccess()))
        #expect(!model.screenRecordingGranted)
    }
}
