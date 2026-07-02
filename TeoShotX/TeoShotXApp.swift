import SwiftUI
import TeoShotKit

/// Custom entry point: when launched with --tcc-probe (by our own
/// ChildProcessScreenRecordingProber) the process answers the TCC query and
/// exits before any UI starts. Otherwise the normal app runs.
@main
enum Main {
    static func main() {
        if TCCProbe.handleIfRequested() { return }
        TeoShotXApp.main()
    }
}

/// TeoShot X — menu-bar-resident capture utility.
/// LSUIElement app: no dock icon, no main window. All entry points live
/// in the status item menu and (from Slice 3 on) global hotkeys.
struct TeoShotXApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("TeoShot X", systemImage: "camera.viewfinder") {
            StatusMenu(
                permissions: appDelegate.permissions,
                showOnboarding: { appDelegate.showOnboarding() }
            )
        }
    }
}
