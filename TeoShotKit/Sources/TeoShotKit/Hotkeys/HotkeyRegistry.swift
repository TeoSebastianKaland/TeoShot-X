import Observation

/// Single owner of all global hotkeys: bindings, conflict detection,
/// persistence, and dispatch to per-action handlers. Features never talk
/// to the OS registration API directly.
@Observable @MainActor
public final class HotkeyRegistry {
    public private(set) var bindings: [HotkeyActionID: HotkeyCombo] = [:]

    private var handlers: [HotkeyActionID: () -> Void] = [:]
    private var registrationIDs: [HotkeyActionID: UInt32] = [:]
    private var nextRegistrationID: UInt32 = 1
    private let registrar: any GlobalHotkeyRegistrating
    private let store: any HotkeyBindingsPersisting

    public init(
        registrar: any GlobalHotkeyRegistrating,
        store: any HotkeyBindingsPersisting = UserDefaultsHotkeyStore()
    ) {
        self.registrar = registrar
        self.store = store
        registrar.onHotkey = { [weak self] id in self?.dispatch(id) }
        if let saved = store.loadBindings() {
            for (action, combo) in saved {
                try? activate(combo, for: action)
            }
        }
    }

    /// Binds `combo` to `action`, replacing that action's previous combo.
    /// Throws `.conflict` if the combo is bound to a different action, and
    /// `.systemRegistrationFailed` if the OS refuses (binding unchanged).
    public func bind(_ combo: HotkeyCombo, to action: HotkeyActionID) throws {
        if let owner = bindings.first(where: { $0.value == combo && $0.key != action })?.key {
            throw HotkeyError.conflict(existing: owner)
        }
        try activate(combo, for: action)
        store.save(bindings)
    }

    public func unbind(_ action: HotkeyActionID) {
        guard bindings[action] != nil else { return }
        if let id = registrationIDs[action] {
            registrar.unregister(id: id)
        }
        bindings[action] = nil
        store.save(bindings)
    }

    /// Applies out-of-the-box bindings on first run only: a store that has
    /// ever been saved (even empty) is the user's configuration.
    public func applyDefaultBindingsIfFirstRun(
        _ defaults: [HotkeyActionID: HotkeyCombo] = HotkeyCombo.defaultBindings
    ) {
        guard store.loadBindings() == nil else { return }
        for (action, combo) in defaults {
            try? bind(combo, to: action)
        }
    }

    public func setHandler(for action: HotkeyActionID, _ handler: @escaping () -> Void) {
        handlers[action] = handler
    }

    private func activate(_ combo: HotkeyCombo, for action: HotkeyActionID) throws {
        let id: UInt32
        if let existing = registrationIDs[action] {
            id = existing
        } else {
            id = nextRegistrationID
            nextRegistrationID += 1
        }
        try registrar.register(combo, id: id) // replaces any prior combo for id
        registrationIDs[action] = id
        bindings[action] = combo
    }

    private func dispatch(_ id: UInt32) {
        guard let action = registrationIDs.first(where: { $0.value == id })?.key else { return }
        handlers[action]?()
    }
}
