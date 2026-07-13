/// Stable identifier for a hotkey-able action. Every feature that wants a
/// global hotkey declares an ID here; nothing registers shortcuts on its own.
public struct HotkeyActionID: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

public extension HotkeyActionID {
    static let captureArea = HotkeyActionID(rawValue: "captureArea")
    static let capturePreviousArea = HotkeyActionID(rawValue: "capturePreviousArea")
    static let captureWindow = HotkeyActionID(rawValue: "captureWindow")
    static let captureFullscreen = HotkeyActionID(rawValue: "captureFullscreen")
    static let recordScreen = HotkeyActionID(rawValue: "recordScreen")
    static let recordWindow = HotkeyActionID(rawValue: "recordWindow")
    static let captureText = HotkeyActionID(rawValue: "captureText")
    static let scrollCapture = HotkeyActionID(rawValue: "scrollCapture")
}

public extension HotkeyCombo {
    /// Out-of-the-box bindings, applied additively: only actions the user
    /// has never bound or cleared receive them. ⌥⇧-based to echo the system
    /// screenshot keys without colliding with ⇧⌘3/4/5.
    static let defaultBindings: [HotkeyActionID: HotkeyCombo] = [
        .captureArea: HotkeyCombo(keyCode: 21, modifiers: [.option, .shift]), // ⌥⇧4
        .capturePreviousArea: HotkeyCombo(keyCode: 18, modifiers: [.option, .shift]), // ⌥⇧1
        .captureWindow: HotkeyCombo(keyCode: 23, modifiers: [.option, .shift]), // ⌥⇧5
        .captureFullscreen: HotkeyCombo(keyCode: 20, modifiers: [.option, .shift]), // ⌥⇧3
        .recordScreen: HotkeyCombo(keyCode: 22, modifiers: [.option, .shift]), // ⌥⇧6
        .recordWindow: HotkeyCombo(keyCode: 25, modifiers: [.option, .shift]), // ⌥⇧9
        .captureText: HotkeyCombo(keyCode: 26, modifiers: [.option, .shift]), // ⌥⇧7
        .scrollCapture: HotkeyCombo(keyCode: 28, modifiers: [.option, .shift]), // ⌥⇧8
    ]

    /// Defaults that existed before configured-action tracking (M0). A
    /// pre-tracking store lacking one of these cleared it deliberately.
    static let preTrackingDefaultActions: Set<HotkeyActionID> = [.captureArea]
}
