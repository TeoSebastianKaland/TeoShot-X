import ServiceManagement
import SwiftUI
import TeoShotKit

struct GeneralSettingsTab: View {
    @Bindable var settings: SettingsStore
    var permissions: PermissionsModel
    var showOnboarding: () -> Void

    @State private var loginItemNotice: String?

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
                    .onChange(of: settings.launchAtLogin) { _, enabled in
                        applyLaunchAtLogin(enabled)
                    }
                if let loginItemNotice {
                    Text(loginItemNotice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Permissions") {
                LabeledContent("Screen Recording") {
                    if permissions.screenRecordingGranted {
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Grant Access…") { showOnboarding() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { await permissions.refreshEffectiveGrant() }
    }

    /// The preference always persists in SettingsStore; OS registration is
    /// best-effort and reported honestly (SMAppService refuses apps running
    /// outside /Applications, which includes dev builds).
    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
            loginItemNotice = nil
        } catch {
            loginItemNotice = "Preference saved, but macOS didn't apply it: \(error.localizedDescription)"
        }
    }
}
