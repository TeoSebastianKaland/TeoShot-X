import CoreGraphics
import Foundation

/// Identifies Finder's desktop-icon window(s) so captures can exclude
/// them, showing clean wallpaper. Probed live on macOS 26.5: Finder owns
/// one screen-sized window per display at exactly
/// kCGDesktopIconWindowLevel (-2147483603); the wallpaper is a DIFFERENT
/// window — Dock-owned at kCGDesktopWindowLevel-1 — so excluding icon
/// windows never touches the backdrop.
public enum DesktopIconWindows {
    public static let iconWindowLayer = Int(CGWindowLevelForKey(.desktopIconWindow))

    /// True only for the Finder-owned icon-layer window. Both conditions
    /// matter: Finder's regular windows sit at layer 0, and nothing else
    /// legitimately occupies the icon layer.
    public static func isDesktopIconWindow(
        ownerBundleID: String?, windowLayer: Int
    ) -> Bool {
        windowLayer == iconWindowLayer && ownerBundleID == "com.apple.finder"
    }
}
