import CoreGraphics
import Foundation

/// Keystroke → display text for the recording overlay HUD ("⇧⌘S").
/// Pure: rides HotkeyCombo's canonical ⌃⌥⇧⌘ ordering and key-name table,
/// plus the CGEventFlags → Modifiers translation the event tap needs.
public enum KeystrokeFormatter {
    public static func display(
        keyCode: UInt32, modifiers: HotkeyCombo.Modifiers
    ) -> String {
        HotkeyCombo(keyCode: keyCode, modifiers: modifiers).description
    }

    /// Only the four chord modifiers translate; caps lock, fn, and device
    /// bits are display noise and dropped.
    public static func modifiers(from flags: CGEventFlags) -> HotkeyCombo.Modifiers {
        var modifiers: HotkeyCombo.Modifiers = []
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        return modifiers
    }
}

/// Input Monitoring — its own TCC domain (ListenEvent), prompted the first
/// time a recording starts with click/keystroke overlays enabled. Same
/// pattern as mic/camera: ask once, degrade honestly. Unlike those, a
/// fresh grant only takes effect after the app relaunches.
public enum InputMonitoringPermission {
    public static var isGranted: Bool {
        CGPreflightListenEventAccess()
    }

    /// Fires the one-time system prompt; returns the CURRENT standing
    /// (false until the user grants and the app restarts).
    @discardableResult
    public static func request() -> Bool {
        CGRequestListenEventAccess()
    }
}
