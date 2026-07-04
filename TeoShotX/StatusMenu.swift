import SwiftUI
import TeoShotKit

/// Contents of the status item menu.
/// Capture actions stay placeholders until M1 wires the CaptureEngine;
/// they are additionally gated on the Screen Recording grant.
struct StatusMenu: View {
    var permissions: PermissionsModel
    var showOnboarding: () -> Void
    var captureArea: () -> Void
    var captureWindow: () -> Void
    var captureFullscreen: () -> Void
    var openProject: () -> Void

    @Environment(\.openSettings) private var openSettings

    /// Flips when M3 lands the recording pipeline.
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
        Button("Capture Area", systemImage: "rectangle.dashed") {
            captureArea()
        }
        .disabled(!permissions.screenRecordingGranted)
        Button("Capture Window", systemImage: "macwindow") {
            captureWindow()
        }
        .disabled(!permissions.screenRecordingGranted)
        Button("Capture Fullscreen", systemImage: "display") {
            captureFullscreen()
        }
        .disabled(!permissions.screenRecordingGranted)
        Button("Record Screen", systemImage: "record.circle") {}
            .disabled(!recordingImplemented || !permissions.screenRecordingGranted)

        Divider()

        Button("Open Project…", systemImage: "archivebox") {
            openProject()
        }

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
