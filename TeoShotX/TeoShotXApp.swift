import SwiftUI

/// TeoShot X — menu-bar-resident capture utility.
/// LSUIElement app: no dock icon, no main window. All entry points live
/// in the status item menu and (from Slice 3 on) global hotkeys.
@main
struct TeoShotXApp: App {
    var body: some Scene {
        MenuBarExtra("TeoShot X", systemImage: "camera.viewfinder") {
            StatusMenu()
        }
    }
}
