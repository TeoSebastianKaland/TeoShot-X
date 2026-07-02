/// Stable identifier for a hotkey-able action. Every feature that wants a
/// global hotkey declares an ID here; nothing registers shortcuts on its own.
public struct HotkeyActionID: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

public extension HotkeyActionID {
    static let captureArea = HotkeyActionID(rawValue: "captureArea")
    static let captureWindow = HotkeyActionID(rawValue: "captureWindow")
    static let captureFullscreen = HotkeyActionID(rawValue: "captureFullscreen")
    static let recordScreen = HotkeyActionID(rawValue: "recordScreen")
}

public extension HotkeyCombo {
    /// Out-of-the-box bindings applied on first run only (a user's explicit
    /// clear is respected). ⌥⇧-based to echo the system screenshot keys
    /// without colliding with ⇧⌘3/4/5.
    static let defaultBindings: [HotkeyActionID: HotkeyCombo] = [
        .captureArea: HotkeyCombo(keyCode: 21, modifiers: [.option, .shift]) // ⌥⇧4
    ]
}
