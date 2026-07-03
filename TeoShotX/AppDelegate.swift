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
    private(set) lazy var quickAccess = QuickAccessOverlayController(settings: settings)

    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "capture")

    private var onboardingController: OnboardingWindowController?
    private var areaSelection: AreaSelectionController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "hotkeys")
        hotkeys.setHandler(for: .captureArea) { [weak self] in
            self?.captureArea()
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

    /// Captures flow into the save pipeline; the Quick Access Overlay
    /// becomes the post-capture route in Slice 4.
    func captureFullscreen() {
        Task {
            do {
                let result = try await captureEngine.perform(FullscreenCapture())
                deliver(result)
            } catch {
                log.error("fullscreen capture failed: \(error)")
            }
        }
    }

    /// Area capture: per-display screen snapshots feed the magnifier, then
    /// the overlay session runs, then the selected region is captured with
    /// the overlay windows excluded from the content filter.
    func captureArea() {
        guard permissions.screenRecordingGranted else {
            showOnboarding()
            return
        }
        guard areaSelection == nil else { return }
        let controller = AreaSelectionController()
        areaSelection = controller

        Task {
            var backdrops: [CGDirectDisplayID: CaptureResult] = [:]
            for screen in NSScreen.screens {
                guard let displayID = screen.displayID else { continue }
                if let shot = try? await captureEngine.perform(FullscreenCapture(displayID: displayID)) {
                    backdrops[displayID] = shot
                }
            }
            controller.begin(backdrops: backdrops) { [weak self] outcome in
                guard let self else { return }
                guard case .selected(let selection) = outcome else {
                    self.areaSelection = nil
                    return
                }
                Task {
                    defer {
                        controller.teardown()
                        self.areaSelection = nil
                    }
                    do {
                        let result = try await self.captureEngine.perform(AreaCapture(
                            displayID: selection.displayID,
                            sourceRect: selection.sourceRect,
                            excludedWindowIDs: selection.excludedWindowIDs
                        ))
                        self.deliver(result)
                    } catch {
                        self.log.error("area capture failed: \(error)")
                    }
                }
            }
        }
    }

    /// Single post-capture route: every capture becomes a Quick Access
    /// card; disk and pasteboard are reached only through its actions.
    /// The card appearing is the success cue, so no icon flash here.
    private func deliver(_ result: CaptureResult) {
        quickAccess.present(result)
    }

    func showOnboarding() {
        if onboardingController == nil {
            onboardingController = OnboardingWindowController(permissions: permissions)
        }
        onboardingController?.show()
    }
}
