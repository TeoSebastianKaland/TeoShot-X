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
    /// Actions the user has ever bound or explicitly cleared (plus defaults
    /// already applied). A defaults pass never touches a configured action.
    private var configuredActions: Set<HotkeyActionID>
    private let registrar: any GlobalHotkeyRegistrating
    private let store: any HotkeyBindingsPersisting

    /// `legacyConfiguredActions`: for stores written before configured-action
    /// tracking, the actions whose defaults existed back then — a legacy
    /// store lacking one of them means the user cleared it deliberately.
    public init(
        registrar: any GlobalHotkeyRegistrating,
        store: any HotkeyBindingsPersisting = UserDefaultsHotkeyStore(),
        legacyConfiguredActions: Set<HotkeyActionID> = HotkeyCombo.preTrackingDefaultActions
    ) {
        self.registrar = registrar
        self.store = store
        let saved = store.loadBindings()
        if let tracked = store.loadConfiguredActions() {
            configuredActions = tracked
        } else if let saved {
            configuredActions = Set(saved.keys).union(legacyConfiguredActions)
        } else {
            configuredActions = []
        }
        registrar.onHotkey = { [weak self] id in self?.dispatch(id) }
        if let saved {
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
        markConfigured(action)
        store.save(bindings)
    }

    public func unbind(_ action: HotkeyActionID) {
        guard bindings[action] != nil else { return }
        if let id = registrationIDs[action] {
            registrar.unregister(id: id)
        }
        bindings[action] = nil
        markConfigured(action) // an explicit clear is a configuration
        store.save(bindings)
    }

    /// Additive defaults: fills only actions the user has never configured,
    /// so new features get out-of-the-box hotkeys on upgrade while explicit
    /// binds AND explicit clears are respected forever.
    public func applyDefaultBindings(
        _ defaults: [HotkeyActionID: HotkeyCombo] = HotkeyCombo.defaultBindings
    ) {
        for (action, combo) in defaults where !configuredActions.contains(action) {
            try? bind(combo, to: action)
        }
    }

    private func markConfigured(_ action: HotkeyActionID) {
        configuredActions.insert(action)
        store.saveConfiguredActions(configuredActions)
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
