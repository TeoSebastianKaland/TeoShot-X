import SwiftUI
import TeoShotKit

/// Contents of the status item menu. Capture and recording entries are
/// gated on the Screen Recording grant; while a recording runs, the
/// recording entry point gives way to Pause/Resume + Stop.
struct StatusMenu: View {
    var permissions: PermissionsModel
    var recording: RecordingController
    var settings: SettingsStore
    var showOnboarding: () -> Void
    var captureArea: () -> Void
    var capturePreviousArea: () -> Void
    var captureWindow: () -> Void
    var captureFullscreen: () -> Void
    var captureAreaWithTimer: (Int) -> Void
    var captureFullscreenWithTimer: (Int) -> Void
    var captureText: () -> Void
    var scrollCapture: () -> Void
    var recordRegion: () -> Void
    var recordWindow: () -> Void
    var recordFullscreen: () -> Void
    var openProject: () -> Void
    var openHistory: () -> Void

    /// Self-timer choices, seconds.
    private let timerDelays = [3, 5, 10]

    @Environment(\.openSettings) private var openSettings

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
        Button("Capture Previous Area", systemImage: "arrow.counterclockwise.square") {
            capturePreviousArea()
        }
        .disabled(!permissions.screenRecordingGranted || settings.lastAreaCaptureRegion == nil)
        Button("Capture Window", systemImage: "macwindow") {
            captureWindow()
        }
        .disabled(!permissions.screenRecordingGranted)
        Button("Capture Fullscreen", systemImage: "display") {
            captureFullscreen()
        }
        .disabled(!permissions.screenRecordingGranted)
        Menu("Capture with Timer", systemImage: "timer") {
            ForEach(timerDelays, id: \.self) { seconds in
                Button("Area in \(seconds) s") { captureAreaWithTimer(seconds) }
            }
            Divider()
            ForEach(timerDelays, id: \.self) { seconds in
                Button("Fullscreen in \(seconds) s") { captureFullscreenWithTimer(seconds) }
            }
        }
        .disabled(!permissions.screenRecordingGranted)
        if recording.isRecording {
            Button(
                recording.isPaused ? "Resume Recording" : "Pause Recording",
                systemImage: recording.isPaused ? "play.circle" : "pause.circle"
            ) {
                recording.togglePause()
            }
            Button("Stop Recording", systemImage: "stop.circle") {
                Task { await recording.stop() }
            }
        } else {
            Menu("Record Screen", systemImage: "record.circle") {
                Button("Record Selected Area…", systemImage: "rectangle.dashed.badge.record") {
                    recordRegion()
                }
                Button("Record Fullscreen", systemImage: "record.circle") {
                    recordFullscreen()
                }
                Button("Record Window…", systemImage: "macwindow") {
                    recordWindow()
                }
            }
            .disabled(!permissions.screenRecordingGranted)
        }

        Divider()

        Button("Open Project…", systemImage: "archivebox") {
            openProject()
        }
        Button("History…", systemImage: "clock.arrow.circlepath") {
            openHistory()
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
