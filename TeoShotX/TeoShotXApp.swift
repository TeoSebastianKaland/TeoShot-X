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
        MenuBarExtra {
            StatusMenu(
                permissions: appDelegate.permissions,
                recording: appDelegate.recording,
                settings: appDelegate.settings,
                showOnboarding: { appDelegate.showOnboarding() },
                captureArea: { appDelegate.captureArea() },
                capturePreviousArea: { appDelegate.capturePreviousArea() },
                captureWindow: { appDelegate.captureWindow() },
                captureFullscreen: { appDelegate.captureFullscreen() },
                captureAreaWithTimer: { appDelegate.captureAreaWithTimer(seconds: $0) },
                captureFullscreenWithTimer: { appDelegate.captureFullscreenWithTimer(seconds: $0) },
                captureText: { appDelegate.captureText() },
                scrollCapture: { appDelegate.scrollCaptureToggle() },
                recordRegion: { appDelegate.beginRegionRecording() },
                recordWindow: { appDelegate.beginWindowRecording() },
                recordFullscreen: { appDelegate.beginFullscreenRecording() },
                openProject: { appDelegate.openProject() },
                openHistory: { appDelegate.showHistory() }
            )
        } label: {
            MenuBarIcon(state: appDelegate.menuBarState)
        }

        Settings {
            SettingsRootView(
                settings: appDelegate.settings,
                hotkeys: appDelegate.hotkeys,
                permissions: appDelegate.permissions,
                historyStore: appDelegate.historyStore,
                showOnboarding: { appDelegate.showOnboarding() }
            )
        }
    }
}

/// Dedicated view so the observable read happens inside a View body —
/// MenuBarExtra's scene-level label closure does not re-evaluate on
/// @Observable changes, a child view does.
private struct MenuBarIcon: View {
    var state: MenuBarState

    var body: some View {
        if let recording = state.recording {
            HStack(spacing: 3) {
                Image(systemName: recording.isPaused ? "pause.fill" : "stop.fill")
                Text(RecordingTimeFormat.minutesSeconds(recording.elapsed))
                    .monospacedDigit()
            }
            .accessibilityLabel(recording.isPaused
                ? "TeoShot X, recording paused"
                : "TeoShot X, recording")
        } else {
            Image(systemName: state.isFlashing ? "bolt.fill" : "camera.viewfinder")
                .accessibilityLabel("TeoShot X")
        }
    }
}
