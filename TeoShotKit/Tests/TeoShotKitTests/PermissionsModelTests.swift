import Testing
@testable import TeoShotKit

/// Mutable grant state shared with the model under test.
private final class FakeTCC: @unchecked Sendable {
    var granted = false
    var grantOnRequest = false
}

private struct FakeChecker: ScreenRecordingPermissionChecking {
    let tcc: FakeTCC

    func isGranted() -> Bool { tcc.granted }

    func requestAccess() -> Bool {
        if tcc.grantOnRequest { tcc.granted = true }
        return tcc.granted
    }
}

@MainActor
struct PermissionsModelTests {
    @Test func initialStateReflectsChecker() {
        let tcc = FakeTCC()
        tcc.granted = true
        let model = PermissionsModel(checker: FakeChecker(tcc: tcc))
        #expect(model.screenRecordingGranted)
    }

    @Test func refreshDetectsGrantWithoutPrompting() {
        let tcc = FakeTCC()
        let model = PermissionsModel(checker: FakeChecker(tcc: tcc))
        #expect(!model.screenRecordingGranted)

        tcc.granted = true // user toggles System Settings while app runs
        model.refresh()
        #expect(model.screenRecordingGranted)
    }

    @Test func refreshDetectsRevocation() {
        let tcc = FakeTCC()
        tcc.granted = true
        let model = PermissionsModel(checker: FakeChecker(tcc: tcc))

        tcc.granted = false
        model.refresh()
        #expect(!model.screenRecordingGranted)
    }

    @Test func requestUpdatesStateOnGrant() {
        let tcc = FakeTCC()
        tcc.grantOnRequest = true
        let model = PermissionsModel(checker: FakeChecker(tcc: tcc))

        #expect(model.requestScreenRecordingAccess())
        #expect(model.screenRecordingGranted)
    }

    @Test func requestLeavesStateDeniedWhenRefused() {
        let tcc = FakeTCC()
        let model = PermissionsModel(checker: FakeChecker(tcc: tcc))

        #expect(!model.requestScreenRecordingAccess())
        #expect(!model.screenRecordingGranted)
    }
}
