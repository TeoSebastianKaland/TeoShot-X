import AppKit
import OSLog
import TeoShotKit

/// Owns app-lifecycle glue SwiftUI scenes can't express: the launch-time
/// permission check and the onboarding window for this LSUIElement app.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let permissions = PermissionsModel()
    let menuBarState = MenuBarState()
    let hotkeys = HotkeyRegistry(registrar: CarbonHotkeyRegistrar())
    let settings = SettingsStore()
    let captureEngine = CaptureEngine()

    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "capture")

    private var onboardingController: OnboardingWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "hotkeys")
        hotkeys.setHandler(for: .captureArea) { [menuBarState] in
            // M1 routes this into the CaptureEngine pipeline; until then the
            // icon flash is the visible proof the global hotkey fired.
            log.info("captureArea hotkey fired")
            menuBarState.flash()
        }
        hotkeys.applyDefaultBindingsIfFirstRun()
        log.info("bindings active: \(self.hotkeys.bindings.map { "\($0.key.rawValue)=\($0.value)" }.joined(separator: ","))")

        // Model init read the launch preflight; that's accurate at launch.
        if !permissions.screenRecordingGranted {
            showOnboarding()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await permissions.refreshEffectiveGrant() }
    }

    /// Slice 1 delivery is the pasteboard; the Quick Access Overlay takes
    /// over as the post-capture route in Slice 4.
    func captureFullscreen() {
        Task {
            do {
                let result = try await captureEngine.perform(FullscreenCapture())
                CapturePasteboard.write(result)
                menuBarState.flash()
            } catch {
                log.error("fullscreen capture failed: \(error)")
            }
        }
    }

    func showOnboarding() {
        if onboardingController == nil {
            onboardingController = OnboardingWindowController(permissions: permissions)
        }
        onboardingController?.show()
    }
}
