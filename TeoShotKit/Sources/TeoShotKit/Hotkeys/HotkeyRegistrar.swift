/// OS-level global hotkey registration, abstracted so HotkeyRegistry is
/// unit-testable. The production implementation is CarbonHotkeyRegistrar.
@MainActor
public protocol GlobalHotkeyRegistrating: AnyObject {
    /// Fired with the registration id when a registered hotkey is pressed.
    var onHotkey: ((UInt32) -> Void)? { get set }

    /// Registers (or re-registers) `combo` under `id`.
    func register(_ combo: HotkeyCombo, id: UInt32) throws

    func unregister(id: UInt32)
}

public enum HotkeyError: Error, Equatable {
    /// The combo is already bound to another action.
    case conflict(existing: HotkeyActionID)
    /// The OS refused the registration (e.g. taken by another app).
    case systemRegistrationFailed(status: Int32)
}
