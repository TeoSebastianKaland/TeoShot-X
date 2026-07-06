import CoreGraphics
import Testing
@testable import TeoShotKit

struct DesktopIconWindowsTests {
    private let iconLayer = DesktopIconWindows.iconWindowLayer

    @Test func layerConstantMatchesCoreGraphics() {
        #expect(iconLayer == Int(CGWindowLevelForKey(.desktopIconWindow)))
        #expect(iconLayer < 0, "the icon layer lives below normal windows")
    }

    @Test func matchesFinderIconWindow() {
        #expect(DesktopIconWindows.isDesktopIconWindow(
            ownerBundleID: "com.apple.finder", windowLayer: iconLayer
        ))
    }

    @Test func rejectsTheWallpaperWindow() {
        // Dock-owned wallpaper at kCGDesktopWindowLevel-1 (probed): must stay.
        #expect(!DesktopIconWindows.isDesktopIconWindow(
            ownerBundleID: "com.apple.dock",
            windowLayer: Int(CGWindowLevelForKey(.desktopWindow)) - 1
        ))
        #expect(!DesktopIconWindows.isDesktopIconWindow(
            ownerBundleID: "com.apple.wallpaper.agent",
            windowLayer: Int(CGWindowLevelForKey(.desktopWindow)) - 2
        ))
    }

    @Test func rejectsFinderDocumentWindows() {
        #expect(!DesktopIconWindows.isDesktopIconWindow(
            ownerBundleID: "com.apple.finder", windowLayer: 0
        ))
    }

    @Test func rejectsIconLayerFromOtherOwners() {
        #expect(!DesktopIconWindows.isDesktopIconWindow(
            ownerBundleID: "com.evil.app", windowLayer: iconLayer
        ))
        #expect(!DesktopIconWindows.isDesktopIconWindow(
            ownerBundleID: nil, windowLayer: iconLayer
        ))
    }
}
