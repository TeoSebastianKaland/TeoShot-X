import Foundation

/// Persistence for hotkey bindings, abstracted for tests.
public protocol HotkeyBindingsPersisting: Sendable {
    /// nil means "never saved" (first run) — distinct from a saved empty
    /// dictionary, which is a user's explicit choice and must be respected.
    func loadBindings() -> [HotkeyActionID: HotkeyCombo]?
    func save(_ bindings: [HotkeyActionID: HotkeyCombo])
    /// Actions the user has ever touched (bound OR explicitly cleared) plus
    /// actions a defaults pass has filled. nil means the store predates
    /// configured-action tracking.
    func loadConfiguredActions() -> Set<HotkeyActionID>?
    func saveConfiguredActions(_ actions: Set<HotkeyActionID>)
}

/// @unchecked: UserDefaults is not marked Sendable but is documented
/// thread-safe, and this struct is otherwise immutable.
public struct UserDefaultsHotkeyStore: HotkeyBindingsPersisting, @unchecked Sendable {
    private let key = "hotkeyBindings"
    private let configuredKey = "hotkeyConfiguredActions"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadBindings() -> [HotkeyActionID: HotkeyCombo]? {
        guard let data = defaults.data(forKey: key),
              let raw = try? JSONDecoder().decode([String: HotkeyCombo].self, from: data)
        else { return nil }
        return Dictionary(uniqueKeysWithValues: raw.map {
            (HotkeyActionID(rawValue: $0.key), $0.value)
        })
    }

    public func save(_ bindings: [HotkeyActionID: HotkeyCombo]) {
        let raw = Dictionary(uniqueKeysWithValues: bindings.map {
            ($0.key.rawValue, $0.value)
        })
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: key)
        }
    }

    public func loadConfiguredActions() -> Set<HotkeyActionID>? {
        guard let raw = defaults.stringArray(forKey: configuredKey) else { return nil }
        return Set(raw.map(HotkeyActionID.init(rawValue:)))
    }

    public func saveConfiguredActions(_ actions: Set<HotkeyActionID>) {
        defaults.set(actions.map(\.rawValue).sorted(), forKey: configuredKey)
    }
}
