import SwiftUI
import TeoShotKit

/// Contents of the status item menu.
/// Capture and settings actions are disabled placeholders until M1 wires
/// them to the CaptureEngine pipeline and Slice 5 adds the settings window.
struct StatusMenu: View {
    var body: some View {
        Button("Capture Area", systemImage: "rectangle.dashed") {}
            .disabled(true)
        Button("Record Screen", systemImage: "record.circle") {}
            .disabled(true)

        Divider()

        Button("Settings…", systemImage: "gearshape") {}
            .disabled(true)

        Divider()

        Text("TeoShot X \(TeoShotKitInfo.version)")

        Button("Quit TeoShot X") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
