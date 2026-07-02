import SwiftUI
import TeoShotKit

/// Root of the Settings scene: one tab per concern, every control bound to
/// the shared stores — no view-local copies of preferences.
struct SettingsRootView: View {
    var settings: SettingsStore
    var hotkeys: HotkeyRegistry
    var permissions: PermissionsModel
    var showOnboarding: () -> Void

    var body: some View {
        TabView {
            GeneralSettingsTab(
                settings: settings,
                permissions: permissions,
                showOnboarding: showOnboarding
            )
            .tabItem { Label("General", systemImage: "gearshape") }

            CaptureSettingsTab(settings: settings)
                .tabItem { Label("Capture", systemImage: "camera.viewfinder") }

            HotkeySettingsTab(hotkeys: hotkeys)
                .tabItem { Label("Hotkeys", systemImage: "keyboard") }

            AboutTab()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        // Grouped Forms are scroll views with no intrinsic height; without a
        // fixed frame the window sizes too short for the taller tabs.
        .frame(width: 500, height: 430)
    }
}
