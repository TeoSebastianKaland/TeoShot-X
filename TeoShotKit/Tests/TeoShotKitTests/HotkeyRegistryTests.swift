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

    func loadBindings() -> [HotkeyActionID: HotkeyCombo]? { saved }
    func save(_ bindings: [HotkeyActionID: HotkeyCombo]) { saved = bindings }
}

private let comboA = HotkeyCombo(keyCode: 21, modifiers: [.option, .shift])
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

    @Test func defaultsApplyOnFirstRunOnly() {
        let fresh = InMemoryStore()
        let registry = HotkeyRegistry(registrar: FakeRegistrar(), store: fresh)
        registry.applyDefaultBindingsIfFirstRun([.captureArea: comboA])
        #expect(registry.bindings[.captureArea] == comboA)

        // A user who cleared everything has a saved-empty store: respected.
        let cleared = InMemoryStore()
        cleared.saved = [:]
        let registry2 = HotkeyRegistry(registrar: FakeRegistrar(), store: cleared)
        registry2.applyDefaultBindingsIfFirstRun([.captureArea: comboA])
        #expect(registry2.bindings.isEmpty)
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
        suite.removePersistentDomain(forName: "HotkeyStoreTests")
    }

    @Test func comboDescriptionUsesMacOSSymbolOrder() {
        let combo = HotkeyCombo(keyCode: 21, modifiers: [.command, .shift, .option, .control])
        #expect(combo.description == "⌃⌥⇧⌘4")
        #expect(comboA.description == "⌥⇧4")
    }
}
