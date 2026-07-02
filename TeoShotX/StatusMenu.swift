import SwiftUI
import TeoShotKit

/// Contents of the status item menu.
/// Capture actions stay placeholders until M1 wires the CaptureEngine;
/// they are additionally gated on the Screen Recording grant.
struct StatusMenu: View {
    var permissions: PermissionsModel
    var showOnboarding: () -> Void

    @Environment(\.openSettings) private var openSettings

    /// Flips in M1 when the capture pipeline exists.
    private let captureImplemented = false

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
            .disabled(!captureImplemented || !permissions.screenRecordingGranted)
        Button("Record Screen", systemImage: "record.circle") {}
            .disabled(!captureImplemented || !permissions.screenRecordingGranted)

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

        Text("TeoShot X \(TeoShotKitInfo.version)")

        Button("Quit TeoShot X") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
