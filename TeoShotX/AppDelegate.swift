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
    private var windowPick: WindowPickController?
    private var editors: [UUID: EditorWindowController] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "hotkeys")
        hotkeys.setHandler(for: .captureArea) { [weak self] in
            self?.captureArea()
        }
        hotkeys.setHandler(for: .captureWindow) { [weak self] in
            self?.captureWindow()
        }
        hotkeys.setHandler(for: .captureFullscreen) { [weak self] in
            self?.captureFullscreen()
        }
        hotkeys.applyDefaultBindings()
        log.info("bindings active: \(self.hotkeys.bindings.map { "\($0.key.rawValue)=\($0.value)" }.joined(separator: ","))")

        quickAccess.annotateHandler = { [weak self] result in
            self?.openEditor(for: result)
        }

        // Model init read the launch preflight; that's accurate at launch.
        if !permissions.screenRecordingGranted {
            showOnboarding()
        }
    }

    func openEditor(for result: CaptureResult) {
        register(EditorWindowController(result: result, settings: settings))
    }

    /// Reopen a .teoshot project for further editing.
    func openProject() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [ProjectFile.contentType]
        panel.directoryURL = settings.saveLocation
        panel.canChooseDirectories = false
        NSApp.activate()
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.openProject(at: url)
        }
    }

    func openProject(at url: URL) {
        do {
            let session = EditorSession(project: try ProjectFile.load(from: url))
            register(EditorWindowController(session: session, settings: settings))
        } catch {
            log.error("project open failed: \(error)")
        }
    }

    /// Finder / `open` hand-off of .teoshot bundles.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.pathExtension == ProjectFile.fileExtension {
            openProject(at: url)
        }
    }

    private func register(_ editor: EditorWindowController) {
        editor.onClose = { [weak self] id in self?.editors[id] = nil }
        editors[editor.id] = editor
        editor.show()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await permissions.refreshEffectiveGrant() }
    }

    /// Fullscreen captures the display under the cursor (main if the
    /// cursor is between displays).
    func captureFullscreen() {
        guard permissions.screenRecordingGranted else {
            showOnboarding()
            return
        }
        let mouse = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let screen = DisplayGeometry.frameIndex(containing: mouse, frames: screens.map(\.frame))
            .map { screens[$0] } ?? NSScreen.main
        Task {
            do {
                let result = try await captureEngine.perform(
                    FullscreenCapture(displayID: screen?.displayID)
                )
                deliver(result)
            } catch {
                log.error("fullscreen capture failed: \(error)")
            }
        }
    }

    /// Window capture: pick mode with hover highlight; the picked window
    /// is captured through a desktop-independent filter (clean edges, no
    /// overlay chrome, shadow per setting).
    func captureWindow() {
        guard permissions.screenRecordingGranted else {
            showOnboarding()
            return
        }
        guard windowPick == nil, areaSelection == nil else { return }
        let controller = WindowPickController()
        windowPick = controller

        Task {
            do {
                let windows = try await WindowEnumerator.pickableWindows(
                    excludingProcessID: ProcessInfo.processInfo.processIdentifier
                )
                controller.begin(windows: windows) { [weak self] outcome in
                    guard let self else { return }
                    guard case .picked(let window) = outcome else {
                        self.windowPick = nil
                        return
                    }
                    Task {
                        defer {
                            controller.teardown()
                            self.windowPick = nil
                        }
                        do {
                            let result = try await self.captureEngine.perform(WindowCapture(
                                windowID: window.id,
                                includeShadow: self.settings.windowCaptureIncludesShadow
                            ))
                            self.deliver(result)
                        } catch {
                            self.log.error("window capture failed: \(error)")
                        }
                    }
                }
            } catch {
                windowPick = nil
                log.error("window enumeration failed: \(error)")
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
