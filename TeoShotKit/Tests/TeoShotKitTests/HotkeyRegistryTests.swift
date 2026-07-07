import Foundation
import Testing
@testable import TeoShotKit

@MainActor
private final class FakeRegistrar: GlobalHotkeyRegistrating {
    var onHotkey: ((UInt32) -> Void)?
    var registered: [UInt32: HotkeyCombo] = [:]
    var failNextRegistration = false

    func register(_ combo: HotkeyCombo, id: UInt32) throws {
        if failNextRegistration {
            failNextRegistration = false
            throw HotkeyError.systemRegistrationFailed(status: -1)
        }
        registered[id] = combo
    }

    func unregister(id: UInt32) {
        registered[id] = nil
    }

    func press(_ id: UInt32) { onHotkey?(id) }
}

private final class InMemoryStore: HotkeyBindingsPersisting, @unchecked Sendable {
    var saved: [HotkeyActionID: HotkeyCombo]?
    var savedConfigured: Set<HotkeyActionID>?

    func loadBindings() -> [HotkeyActionID: HotkeyCombo]? { saved }
    func save(_ bindings: [HotkeyActionID: HotkeyCombo]) { saved = bindings }
    func loadConfiguredActions() -> Set<HotkeyActionID>? { savedConfigured }
    func saveConfiguredActions(_ actions: Set<HotkeyActionID>) { savedConfigured = actions }
}

private let comboA = HotkeyCombo(keyCode: 21, modifiers: [.option, .shift])
private let comboA2 = HotkeyCombo(keyCode: 23, modifiers: [.option, .shift])
private let comboB = HotkeyCombo(keyCode: 15, modifiers: [.command, .shift])

@MainActor
struct HotkeyRegistryTests {
    @Test func bindRegistersWithSystemAndPersists() throws {
        let registrar = FakeRegistrar()
        let store = InMemoryStore()
        let registry = HotkeyRegistry(registrar: registrar, store: store)

        try registry.bind(comboA, to: .captureArea)

        #expect(registry.bindings[.captureArea] == comboA)
        #expect(registrar.registered.values.contains(comboA))
        #expect(store.saved?[.captureArea] == comboA)
    }

    @Test func bindingSameComboToOtherActionThrowsConflict() throws {
        let registry = HotkeyRegistry(registrar: FakeRegistrar(), store: InMemoryStore())
        try registry.bind(comboA, to: .captureArea)

        #expect(throws: HotkeyError.conflict(existing: .captureArea)) {
            try registry.bind(comboA, to: .recordScreen)
        }
        #expect(registry.bindings[.recordScreen] == nil)
        #expect(registry.bindings[.captureArea] == comboA)
    }

    @Test func rebindingSameActionReplacesCombo() throws {
        let registrar = FakeRegistrar()
        let registry = HotkeyRegistry(registrar: registrar, store: InMemoryStore())
        try registry.bind(comboA, to: .captureArea)

        try registry.bind(comboB, to: .captureArea)

        #expect(registry.bindings[.captureArea] == comboB)
        #expect(registrar.registered.values.contains(comboB))
        #expect(!registrar.registered.values.contains(comboA))
    }

    @Test func unbindRemovesBindingAndSystemRegistration() throws {
        let registrar = FakeRegistrar()
        let store = InMemoryStore()
        let registry = HotkeyRegistry(registrar: registrar, store: store)
        try registry.bind(comboA, to: .captureArea)

        registry.unbind(.captureArea)

        #expect(registry.bindings.isEmpty)
        #expect(registrar.registered.isEmpty)
        #expect(store.saved?.isEmpty == true)
    }

    @Test func systemFailureLeavesBindingUnchanged() throws {
        let registrar = FakeRegistrar()
        let registry = HotkeyRegistry(registrar: registrar, store: InMemoryStore())
        try registry.bind(comboA, to: .captureArea)

        registrar.failNextRegistration = true
        #expect(throws: HotkeyError.systemRegistrationFailed(status: -1)) {
            try registry.bind(comboB, to: .captureArea)
        }
        #expect(registry.bindings[.captureArea] == comboA)
    }

    @Test func persistenceRoundTripRestoresAndReregisters() throws {
        let store = InMemoryStore()
        let first = HotkeyRegistry(registrar: FakeRegistrar(), store: store)
        try first.bind(comboA, to: .captureArea)
        try first.bind(comboB, to: .recordScreen)

        let registrar2 = FakeRegistrar()
        let second = HotkeyRegistry(registrar: registrar2, store: store)

        #expect(second.bindings == [.captureArea: comboA, .recordScreen: comboB])
        #expect(Set(registrar2.registered.values) == Set([comboA, comboB]))
    }

    @Test func pressDispatchesToBoundHandler() throws {
        let registrar = FakeRegistrar()
        let registry = HotkeyRegistry(registrar: registrar, store: InMemoryStore())
        try registry.bind(comboA, to: .captureArea)

        var fired = 0
        registry.setHandler(for: .captureArea) { fired += 1 }
        let id = try #require(registrar.registered.first(where: { $0.value == comboA })?.key)

        registrar.press(id)
        #expect(fired == 1)
    }

    @Test func defaultsAllApplyOnFirstRun() {
        let registry = HotkeyRegistry(registrar: FakeRegistrar(), store: InMemoryStore())

        registry.applyDefaultBindings([.captureArea: comboA, .captureWindow: comboB])

        #expect(registry.bindings[.captureArea] == comboA)
        #expect(registry.bindings[.captureWindow] == comboB)
    }

    @Test func upgradeFillsOnlyGenuinelyNewActions() {
        // An M0-era store: captureArea bound, no configured-action tracking.
        let store = InMemoryStore()
        store.saved = [.captureArea: comboB] // user rebound area to a custom combo
        let registry = HotkeyRegistry(registrar: FakeRegistrar(), store: store)

        registry.applyDefaultBindings([.captureArea: comboA, .captureWindow: comboA2])

        // The new action gets its default; the user's custom area combo is untouched.
        #expect(registry.bindings[.captureWindow] == comboA2)
        #expect(registry.bindings[.captureArea] == comboB)
    }

    @Test func preTrackingClearedDefaultStaysCleared() {
        // M0 user cleared the only M0 default (captureArea): saved-empty
        // store, no tracking. captureArea must stay cleared, but actions
        // that never existed back then still get their defaults.
        let store = InMemoryStore()
        store.saved = [:]
        let registry = HotkeyRegistry(
            registrar: FakeRegistrar(), store: store,
            legacyConfiguredActions: [.captureArea]
        )

        registry.applyDefaultBindings([.captureArea: comboA, .captureFullscreen: comboB])

        #expect(registry.bindings[.captureArea] == nil)
        #expect(registry.bindings[.captureFullscreen] == comboB)
    }

    @Test func explicitlyClearedActionStaysClearedAcrossRelaunch() throws {
        let store = InMemoryStore()
        let first = HotkeyRegistry(registrar: FakeRegistrar(), store: store)
        first.applyDefaultBindings([.captureArea: comboA, .captureWindow: comboB])
        first.unbind(.captureWindow)

        // Relaunch: defaults run again, the cleared action must stay empty.
        let second = HotkeyRegistry(registrar: FakeRegistrar(), store: store)
        second.applyDefaultBindings([.captureArea: comboA, .captureWindow: comboB])

        #expect(second.bindings[.captureWindow] == nil)
        #expect(second.bindings[.captureArea] == comboA)
    }

    @Test func newActionsGainShippedDefaultsOnUpgrade() {
        // An M2-era store: only the original capture defaults applied.
        let store = InMemoryStore()
        let newActions: Set<HotkeyActionID> = [.recordScreen, .captureText, .scrollCapture]
        let m2Defaults = HotkeyCombo.defaultBindings.filter { !newActions.contains($0.key) }
        let m2 = HotkeyRegistry(registrar: FakeRegistrar(), store: store)
        m2.applyDefaultBindings(m2Defaults)

        // Relaunch on the current build: the shipped defaults pass runs.
        let upgraded = HotkeyRegistry(registrar: FakeRegistrar(), store: store)
        upgraded.applyDefaultBindings()

        #expect(upgraded.bindings[.recordScreen]
            == HotkeyCombo(keyCode: 22, modifiers: [.option, .shift])) // ⌥⇧6
        #expect(upgraded.bindings[.captureText]
            == HotkeyCombo(keyCode: 26, modifiers: [.option, .shift])) // ⌥⇧7
        #expect(upgraded.bindings[.scrollCapture]
            == HotkeyCombo(keyCode: 28, modifiers: [.option, .shift])) // ⌥⇧8
        for (action, combo) in m2Defaults {
            #expect(upgraded.bindings[action] == combo, "existing bindings must be untouched")
        }
    }

    @Test func userDefaultsStoreRoundTrip() throws {
        let suite = try #require(UserDefaults(suiteName: "HotkeyStoreTests"))
        suite.removePersistentDomain(forName: "HotkeyStoreTests")
        let store = UserDefaultsHotkeyStore(defaults: suite)

        #expect(store.loadBindings() == nil) // never saved

        store.save([.captureArea: comboA, .recordScreen: comboB])
        #expect(store.loadBindings() == [.captureArea: comboA, .recordScreen: comboB])

        store.save([:])
        #expect(store.loadBindings() == [:]) // saved-empty ≠ never-saved

        #expect(store.loadConfiguredActions() == nil) // never saved
        store.saveConfiguredActions([.captureArea, .captureWindow])
        #expect(store.loadConfiguredActions() == [.captureArea, .captureWindow])
        store.saveConfiguredActions([])
        #expect(store.loadConfiguredActions() == []) // saved-empty ≠ never-saved
        suite.removePersistentDomain(forName: "HotkeyStoreTests")
    }

    @Test func comboDescriptionUsesMacOSSymbolOrder() {
        let combo = HotkeyCombo(keyCode: 21, modifiers: [.command, .shift, .option, .control])
        #expect(combo.description == "⌃⌥⇧⌘4")
        #expect(comboA.description == "⌥⇧4")
    }
}
