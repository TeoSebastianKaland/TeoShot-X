import SwiftUI
import TeoShotKit

/// Contents of the status item menu.
/// Capture actions stay placeholders until M1 wires the CaptureEngine;
/// they are additionally gated on the Screen Recording grant.
struct StatusMenu: View {
    var permissions: PermissionsModel
    var showOnboarding: () -> Void
    var captureFullscreen: () -> Void

    @Environment(\.openSettings) private var openSettings

    /// Flips per action as capturers land: area in M1 Slice 3, recording in M3.
    private let areaCaptureImplemented = false
    private let recordingImplemented = false

    var body: some View {
        // Menu open is a focus event: opening the status menu does not
        // activate an LSUIElement app, so re-read the grant here or the
        // menu renders stale permission state.
        Group {
            menuItems
        }
        .onAppear {
            Task { await permissions.refreshEffectiveGrant() }
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("Capture Area", systemImage: "rectangle.dashed") {}
            .disabled(!areaCaptureImplemented || !permissions.screenRecordingGranted)
        Button("Capture Fullscreen", systemImage: "display") {
            captureFullscreen()
        }
        .disabled(!permissions.screenRecordingGranted)
        Button("Record Screen", systemImage: "record.circle") {}
            .disabled(!recordingImplemented || !permissions.screenRecordingGranted)

        if !permissions.screenRecordingGranted {
            Divider()
            Button("Screen Recording Access Required…",
                   systemImage: "exclamationmark.triangle.fill") {
                showOnboarding()
            }
        }

        Divider()

        Button("Settings…", systemImage: "gearshape") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")

        Divider()

        Text("TeoShot X \(AppInfo.marketingVersion)")

        Button("Quit TeoShot X") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
