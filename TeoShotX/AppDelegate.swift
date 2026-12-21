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
    private(set) lazy var webcamOverlay = WebcamOverlayController(settings: settings)
    private(set) lazy var pins = PinsController(settings: settings)
    private(set) lazy var inputOverlay = InputOverlayController()
    private(set) lazy var scrollCapture = ScrollCaptureController()
    private(set) lazy var recording = RecordingController(
        menuBar: menuBarState, webcam: webcamOverlay, inputOverlay: inputOverlay
    )
    /// The capture ledger. A failed container open (exotic: Application
    /// Support unwritable) degrades to a nil store — history browsing shows
    /// empty, the app keeps working.
    private(set) lazy var historyStore: CaptureHistoryStore? = {
        do {
            let store = try CaptureHistoryStore()
            store.retention = settings.historyRetention
            store.fullImageBudgetBytes = settings.historyImageBudgetBytes
            return store
        } catch {
            log.error("history store unavailable: \(error)")
            return nil
        }
    }()
    private(set) lazy var history = HistoryWindowController(store: historyStore, settings: settings)

    /// App-owned chrome stills must never show: the Quick Access cards, the
    /// webcam bubble, every pinned capture, and a live countdown HUD. Recording streams
    /// deliberately do NOT use this — bubbles and pins are on screen to be
    /// recorded.
    private var stillCaptureExclusions: [CGWindowID] {
        (quickAccess.windowID.map { [$0] } ?? [])
            + (webcamOverlay.windowID.map { [$0] } ?? [])
            + pins.windowIDs
            + inputOverlay.windowIDs
            + (scrollCapture.windowID.map { [$0] } ?? [])
            + (countdown?.windowID.map { [$0] } ?? [])
    }
    private var countdown: CountdownHUDController?
    private let toast = ToastController()

    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "capture")

    private var onboardingController: OnboardingWindowController?
    private var areaSelection: AreaSelectionController?
    private var windowPick: WindowPickController?
    private var editors: [UUID: EditorWindowController] = [:]
    private var trimmers: [UUID: TrimWindowController] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "hotkeys")
        hotkeys.setHandler(for: .captureArea) { [weak self] in
            self?.captureArea()
        }
        hotkeys.setHandler(for: .capturePreviousArea) { [weak self] in
            self?.capturePreviousArea()
        }
        hotkeys.setHandler(for: .captureWindow) { [weak self] in
            self?.captureWindow()
        }
        hotkeys.setHandler(for: .captureFullscreen) { [weak self] in
            self?.captureFullscreen()
        }
        hotkeys.setHandler(for: .recordScreen) { [weak self] in
            self?.recordScreenHotkey()
        }
        hotkeys.setHandler(for: .recordWindow) { [weak self] in
            self?.recordWindowHotkey()
        }
        hotkeys.setHandler(for: .captureText) { [weak self] in
            self?.captureText()
        }
        hotkeys.setHandler(for: .scrollCapture) { [weak self] in
            self?.scrollCaptureToggle()
        }
        hotkeys.applyDefaultBindings()
        log.info("bindings active: \(self.hotkeys.bindings.map { "\($0.key.rawValue)=\($0.value)" }.joined(separator: ","))")

        quickAccess.annotateHandler = { [weak self] result, recordID in
            self?.openEditor(for: result, recordID: recordID)
        }
        history.editHandler = { [weak self] result in
            self?.openHistoryEditor(for: result)
        }
        recording.deliver = { [weak self] result in
            self?.deliverRecording(result)
        }
        recording.streamDied = { [weak self] target in
            let message = if case .window = target {
                "Recording stopped — window closed"
            } else {
                "Recording stopped — display disconnected"
            }
            self?.toast.show(icon: "exclamationmark.triangle", message: message)
        }
        quickAccess.trimHandler = { [weak self] result, recordID in
            self?.openTrimWindow(for: result, recordID: recordID)
        }
        quickAccess.dispositionHandler = { [weak self] recordID, disposition in
            self?.historyStore?.updateDisposition(id: recordID, disposition)
        }
        quickAccess.pinHandler = { [weak self] result, recordID in
            self?.pins.pin(result, historyRecordID: recordID)
        }
        pins.returnHandler = { [weak self] result, recordID in
            guard let self else { return }
            // Unpinned, not re-captured: the same record is outstanding
            // again until the returned card has its own exit.
            if let recordID {
                self.historyStore?.updateDisposition(id: recordID, .pending)
            }
            self.quickAccess.present(result, historyRecordID: recordID)
        }
        scrollCapture.stillExclusions = { [weak self] in
            self?.stillCaptureExclusions ?? []
        }
        scrollCapture.deliver = { [weak self] result, stitch in
            guard let self else { return }
            self.deliver(result)
            if stitch.gaps > 0 || stitch.ambiguousJoins > 0 {
                self.toast.show(
                    icon: "exclamationmark.triangle",
                    message: "Stitched with \(stitch.gaps + stitch.ambiguousJoins) uncertain seam(s)"
                )
            }
        }

        // The retention contract's LAUNCH trigger (the insert trigger lives
        // in the store): expired records die before any UI can show them.
        // The orphan sweep then reaps image files a crash or mid-flight
        // delete left behind with no record.
        historyStore?.pruneExpired()
        historyStore?.sweepOrphanedImages()

        // Drag-out temp files leak nothing: the launch sweep reaps any slot a
        // prior run's grace-delete missed (age-gated, so nothing in flight).
        DragOutTempStore.sweep()

        // Model init read the launch preflight; that's accurate at launch.
        if !permissions.screenRecordingGranted {
            showOnboarding()
        }
    }

    func showHistory() {
        history.show()
    }

    func openEditor(for result: CaptureResult, recordID: UUID?) {
        register(EditorWindowController(result: result, settings: settings), recordID: recordID)
    }

    /// Edit from history: the editor opens UNBOUND — no originating card,
    /// no record binding. Done delivers a NEW capture through the normal
    /// pipeline (its own record, born pending); Save mints a new record
    /// resolved .saved; cancel just closes (the openProject precedent).
    /// The ORIGINAL record is never rebound: rebinding would overwrite its
    /// concluded disposition and orphan its saved file.
    func openHistoryEditor(for result: CaptureResult) {
        register(
            EditorWindowController(session: EditorSession(result: result), settings: settings),
            recordID: nil,
            doneDeliversNewCapture: true
        )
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
            // Disk-opened project: no originating card, no history record.
            // Done still delivers a fresh pending card (recordID nil); cancel
            // just closes.
            register(EditorWindowController(session: session, settings: settings), recordID: nil)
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

    /// `doneDeliversNewCapture` marks a history-originated editor: it has
    /// no card and no record, so Done routes through deliver() (new record,
    /// full S4c lifecycle) and Save mints a new record resolved .saved.
    private func register(
        _ editor: EditorWindowController, recordID: UUID?,
        doneDeliversNewCapture: Bool = false
    ) {
        editor.onClose = { [weak self] id in self?.editors[id] = nil }
        // The editor hands its outcome back here (mirrors the trim window):
        // Done re-presents the baked card, cancel re-presents the original,
        // Save resolves the record to .saved. Same record throughout — no
        // new record, no double-count. The editor never touches the stack
        // or history directly; this closure is the only bridge.
        editor.onFinish = { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .done(let baked):
                if doneDeliversNewCapture {
                    self.deliver(baked)
                } else {
                    self.quickAccess.present(baked, historyRecordID: recordID)
                }
            case .saved(let url, let flattened):
                if let recordID {
                    self.historyStore?.updateDisposition(id: recordID, .saved(url))
                } else if doneDeliversNewCapture {
                    self.recordHistoryEditorSave(flattened, at: url)
                }
            case .cancelled(let original):
                if let original {
                    self.quickAccess.present(original, historyRecordID: recordID)
                }
            }
        }
        editors[editor.id] = editor
        editor.show()
    }

    /// A history-originated editor saved straight to disk: mint the NEW
    /// record — the fresh-capture lifecycle, just resolved immediately.
    /// No full-image copy; the user's file is the master from birth
    /// (matching the saved-resolution dedupe).
    private func recordHistoryEditorSave(_ flattened: CaptureResult, at url: URL) {
        guard let store = historyStore else { return }
        let id = store.record(
            kind: HistoryItemKind(captureKind: flattened.kind),
            capturedAt: flattened.capturedAt,
            pixelWidth: flattened.image.width,
            pixelHeight: flattened.image.height,
            thumbnailSource: flattened.image
        )
        store.updateDisposition(id: id, .saved(url))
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
                let result = try await captureEngine.perform(FullscreenCapture(
                    displayID: screen?.displayID,
                    excludedWindowIDs: stillCaptureExclusions,
                    hidesDesktopIcons: settings.hidesDesktopIconsDuringCapture
                ))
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
                if let shot = try? await captureEngine.perform(FullscreenCapture(
                    displayID: displayID,
                    excludedWindowIDs: stillCaptureExclusions,
                    hidesDesktopIcons: settings.hidesDesktopIconsDuringCapture
                )) {
                    backdrops[displayID] = shot
                }
            }
            let frozen = self.settings.freezesScreenDuringAreaSelection
            controller.begin(backdrops: backdrops, frozen: frozen) { [weak self] outcome in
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
                        // Frozen mode crops the backdrop the user was
                        // actually looking at; a missing backdrop (per-
                        // display capture failed) falls back to live.
                        let capturer: any Capturable
                        if frozen, let backdrop = backdrops[selection.displayID] {
                            capturer = FrozenAreaCapture(
                                source: backdrop, sourceRect: selection.sourceRect
                            )
                        } else {
                            capturer = AreaCapture(
                                displayID: selection.displayID,
                                sourceRect: selection.sourceRect,
                                excludedWindowIDs: selection.excludedWindowIDs + self.stillCaptureExclusions,
                                hidesDesktopIcons: self.settings.hidesDesktopIconsDuringCapture
                            )
                        }
                        let result = try await self.captureEngine.perform(capturer)
                        // Only a capture that actually landed becomes the
                        // re-fire target; a failure keeps the last good one.
                        self.settings.lastAreaCaptureRegion = AreaCaptureRegion(
                            displayID: selection.displayID, sourceRect: selection.sourceRect
                        )
                        self.deliver(result)
                    } catch {
                        self.log.error("area capture failed: \(error)")
                    }
                }
            }
        }
    }

    /// Re-grabs the last area selection with no selection UI — same
    /// AreaCapture, same delivery. Refuses (toast, region kept) when no
    /// region exists or it no longer fits the current displays: a stale
    /// region may fit again after re-docking, and clipping or remapping
    /// would capture content the user never chose.
    func capturePreviousArea() {
        guard permissions.screenRecordingGranted else {
            showOnboarding()
            return
        }
        guard let region = settings.lastAreaCaptureRegion else {
            toast.show(icon: "rectangle.dashed", message: "No previous area captured yet")
            return
        }
        let screen = NSScreen.screens.first { $0.displayID == region.displayID }
        guard let screen, region.fits(inDisplaySizePoints: screen.frame.size) else {
            toast.show(
                icon: "exclamationmark.triangle",
                message: "Previous area doesn't fit the current displays"
            )
            return
        }
        Task {
            do {
                let result = try await captureEngine.perform(AreaCapture(
                    displayID: region.displayID,
                    sourceRect: region.sourceRect,
                    excludedWindowIDs: stillCaptureExclusions,
                    hidesDesktopIcons: settings.hidesDesktopIconsDuringCapture
                ))
                deliver(result)
            } catch {
                log.error("previous-area capture failed: \(error)")
            }
        }
    }

    /// Self-timer fullscreen: countdown first, then the normal capture.
    func captureFullscreenWithTimer(seconds: Int) {
        guard permissions.screenRecordingGranted else {
            showOnboarding()
            return
        }
        guard countdown == nil else { return }
        Task {
            guard await runCountdown(seconds: seconds) else { return }
            captureFullscreen()
        }
    }

    /// Self-timer area: select the region FIRST (that's the setup step the
    /// timer exists for), then count down, then capture that region live.
    /// Freeze mode is deliberately ignored here — the timer's whole point
    /// is capturing the screen's FUTURE state.
    func captureAreaWithTimer(seconds: Int) {
        guard permissions.screenRecordingGranted else {
            showOnboarding()
            return
        }
        guard areaSelection == nil, windowPick == nil, countdown == nil else { return }
        let controller = AreaSelectionController()
        areaSelection = controller

        Task {
            var backdrops: [CGDirectDisplayID: CaptureResult] = [:]
            for screen in NSScreen.screens {
                guard let displayID = screen.displayID else { continue }
                if let shot = try? await captureEngine.perform(FullscreenCapture(
                    displayID: displayID,
                    excludedWindowIDs: stillCaptureExclusions,
                    hidesDesktopIcons: settings.hidesDesktopIconsDuringCapture
                )) {
                    backdrops[displayID] = shot
                }
            }
            controller.begin(backdrops: backdrops) { [weak self] outcome in
                guard let self else { return }
                controller.teardown()
                self.areaSelection = nil
                guard case .selected(let selection) = outcome else { return }
                Task {
                    guard await self.runCountdown(seconds: seconds) else { return }
                    do {
                        let result = try await self.captureEngine.perform(AreaCapture(
                            displayID: selection.displayID,
                            sourceRect: selection.sourceRect,
                            excludedWindowIDs: self.stillCaptureExclusions,
                            hidesDesktopIcons: self.settings.hidesDesktopIconsDuringCapture
                        ))
                        self.settings.lastAreaCaptureRegion = AreaCaptureRegion(
                            displayID: selection.displayID, sourceRect: selection.sourceRect
                        )
                        self.deliver(result)
                    } catch {
                        self.log.error("timed area capture failed: \(error)")
                    }
                }
            }
        }
    }

    /// One countdown at a time; the HUD tears itself down before this
    /// returns, so the capture that follows sees a clean screen.
    private func runCountdown(seconds: Int) async -> Bool {
        let hud = CountdownHUDController(seconds: seconds)
        countdown = hud
        let fired = await hud.run()
        countdown = nil
        if !fired {
            log.info("self-timer cancelled")
        }
        return fired
    }

    /// Scrolling capture: ⌥⇧8 (or the menu) toggles the whole flow —
    /// select region, scroll, press again (or the chip) to stitch.
    func scrollCaptureToggle() {
        guard permissions.screenRecordingGranted else {
            showOnboarding()
            return
        }
        guard scrollCapture.isActive || (areaSelection == nil && windowPick == nil) else { return }
        scrollCapture.toggle { [weak self] in
            guard let self else { return [:] }
            var backdrops: [CGDirectDisplayID: CaptureResult] = [:]
            for screen in NSScreen.screens {
                guard let displayID = screen.displayID else { continue }
                if let shot = try? await self.captureEngine.perform(FullscreenCapture(
                    displayID: displayID,
                    excludedWindowIDs: self.stillCaptureExclusions
                )) {
                    backdrops[displayID] = shot
                }
            }
            return backdrops
        }
    }

    /// OCR: select an area, recognize on-device, text to clipboard, toast
    /// confirms. The capture itself never lands in the Quick Access stack —
    /// the product of this action is text, not an image.
    func captureText() {
        guard permissions.screenRecordingGranted else {
            showOnboarding()
            return
        }
        guard areaSelection == nil, windowPick == nil else { return }
        let controller = AreaSelectionController()
        areaSelection = controller

        Task {
            var backdrops: [CGDirectDisplayID: CaptureResult] = [:]
            for screen in NSScreen.screens {
                guard let displayID = screen.displayID else { continue }
                if let shot = try? await captureEngine.perform(FullscreenCapture(
                    displayID: displayID,
                    excludedWindowIDs: stillCaptureExclusions
                )) {
                    backdrops[displayID] = shot
                }
            }
            controller.begin(backdrops: backdrops) { [weak self] outcome in
                guard let self else { return }
                controller.teardown()
                self.areaSelection = nil
                guard case .selected(let selection) = outcome else { return }
                Task {
                    do {
                        let result = try await self.captureEngine.perform(AreaCapture(
                            displayID: selection.displayID,
                            sourceRect: selection.sourceRect,
                            excludedWindowIDs: selection.excludedWindowIDs + self.stillCaptureExclusions
                        ))
                        let lines = try await TextRecognizer.recognize(in: result.image)
                        let text = TextRecognizer.joinedText(lines)
                        if text.isEmpty {
                            self.toast.show(icon: "text.magnifyingglass", message: "No text found")
                        } else {
                            CapturePasteboard.write(text: text)
                            self.toast.show(
                                icon: "checkmark.circle.fill",
                                message: "Copied \(text.count) characters"
                            )
                        }
                        self.log.info("ocr: \(lines.count) lines, \(text.count) characters")
                    } catch {
                        self.log.error("capture text failed: \(error)")
                        self.toast.show(icon: "exclamationmark.triangle", message: "Text capture failed")
                    }
                }
            }
        }
    }

    /// ⌥⇧6 toggles: starts region selection when idle, stops the active
    /// recording otherwise — the ⇧⌘5 convention, and stopping must not
    /// require the mouse.
    func recordScreenHotkey() {
        if recording.isRecording {
            Task { await recording.stop() }
        } else {
            beginRegionRecording()
        }
    }

    /// ⌥⇧9, same toggle convention as ⌥⇧6: window pick when idle, stops
    /// the active recording otherwise.
    func recordWindowHotkey() {
        if recording.isRecording {
            Task { await recording.stop() }
        } else {
            beginWindowRecording()
        }
    }

    /// Window recording rides the M1 window-pick flow, then records via the
    /// desktop-independent window filter. The pick panels are torn down
    /// BEFORE the stream starts (the region-recording rule); the filter
    /// couldn't see them anyway, but the chrome must be gone when the chip
    /// appears. Webcam/click/keystroke overlays are screen-level windows a
    /// window filter can never capture, so they're suppressed rather than
    /// shown on screen falsely implying they're recorded.
    func beginWindowRecording() {
        guard permissions.screenRecordingGranted else {
            showOnboarding()
            return
        }
        guard !recording.isRecording, windowPick == nil, areaSelection == nil else { return }
        let controller = WindowPickController()
        windowPick = controller

        Task {
            do {
                let windows = try await WindowEnumerator.pickableWindows(
                    excludingProcessID: ProcessInfo.processInfo.processIdentifier
                )
                controller.begin(windows: windows) { [weak self] outcome in
                    guard let self else { return }
                    controller.teardown()
                    self.windowPick = nil
                    guard case .picked(let window) = outcome else { return }
                    Task {
                        let audio = await self.resolveAudioOptions()
                        await self.recording.start(
                            target: .window(window.id),
                            systemAudio: audio.systemAudio,
                            microphone: audio.microphone,
                            showWebcam: false,
                            showClicks: false,
                            showKeystrokes: false
                        )
                    }
                }
            } catch {
                windowPick = nil
                log.error("window enumeration failed: \(error)")
            }
        }
    }

    /// Region recording rides the same selection overlay as area capture.
    /// One difference: the panels are torn down BEFORE the stream starts —
    /// a recording must never show the selection chrome, teardown is
    /// synchronous, and SCStream startup takes strictly longer than the
    /// panel close. Their window IDs are excluded from the filter as a
    /// second line of defense.
    func beginRegionRecording() {
        guard permissions.screenRecordingGranted else {
            showOnboarding()
            return
        }
        guard !recording.isRecording, areaSelection == nil, windowPick == nil else { return }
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
                controller.teardown()
                self.areaSelection = nil
                guard case .selected(let selection) = outcome else { return }
                Task {
                    let audio = await self.resolveAudioOptions()
                    await self.recording.start(
                        target: .region(displayID: selection.displayID, rect: selection.sourceRect),
                        excludedWindowIDs: selection.excludedWindowIDs,
                        systemAudio: audio.systemAudio,
                        microphone: audio.microphone,
                        showWebcam: self.settings.showsWebcamOverlay,
                        hidesDesktopIcons: self.settings.hidesDesktopIconsDuringCapture,
                        showClicks: self.settings.showsClickRipples,
                        showKeystrokes: self.settings.showsKeystrokeOverlay
                    )
                }
            }
        }
    }

    /// Records the display under the cursor, same rule as fullscreen capture.
    func beginFullscreenRecording() {
        guard permissions.screenRecordingGranted else {
            showOnboarding()
            return
        }
        guard !recording.isRecording else { return }
        let mouse = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let screen = DisplayGeometry.frameIndex(containing: mouse, frames: screens.map(\.frame))
            .map { screens[$0] } ?? NSScreen.main
        guard let displayID = screen?.displayID else { return }
        Task {
            let audio = await resolveAudioOptions()
            await recording.start(
                target: .display(displayID),
                systemAudio: audio.systemAudio,
                microphone: audio.microphone,
                showWebcam: settings.showsWebcamOverlay,
                hidesDesktopIcons: settings.hidesDesktopIconsDuringCapture,
                showClicks: settings.showsClickRipples,
                showKeystrokes: settings.showsKeystrokeOverlay
            )
        }
    }

    /// Turns the audio settings into the flags a recording starts with.
    /// The mic is the only one that can prompt: enabling it in Settings is
    /// intent, but the first recording is where we ask macOS for the grant.
    /// A denied mic degrades to a silent-mic recording rather than blocking.
    private func resolveAudioOptions() async -> (systemAudio: Bool, microphone: Bool) {
        let systemAudio = settings.recordsSystemAudio
        guard settings.recordsMicrophone else { return (systemAudio, false) }
        let micGranted = await MicrophonePermission.request()
        if !micGranted {
            log.error("microphone enabled but access not granted; recording without mic")
        }
        return (systemAudio, micGranted)
    }

    /// Single post-capture route: every capture becomes a Quick Access
    /// card; disk and pasteboard are reached only through its actions.
    /// The card appearing is the success cue, so no icon flash here.
    /// Record-at-delivery (S4c): the history record is born PENDING here
    /// and resolved by the card's exit.
    private func deliver(_ result: CaptureResult) {
        let recordID = historyStore?.record(
            kind: HistoryItemKind(captureKind: result.kind),
            capturedAt: result.capturedAt,
            pixelWidth: result.image.width,
            pixelHeight: result.image.height,
            thumbnailSource: result.image,
            fullImage: result
        )
        quickAccess.present(result, historyRecordID: recordID)
    }

    /// Trim window: takes the card's place while open; a cancelled or
    /// GIF-only session hands the recording back to the stack — with the
    /// SAME history record, never a second one. A trim-save resolves that
    /// record to saved(url).
    private func openTrimWindow(for result: RecordingResult, recordID: UUID?) {
        let controller = TrimWindowController(recording: result, settings: settings)
        controller.onSavedToDisk = { [weak self] url in
            guard let recordID else { return }
            self?.historyStore?.updateDisposition(id: recordID, .saved(url))
        }
        controller.onClose = { [weak self] id, handBack in
            guard let self else { return }
            self.trimmers[id] = nil
            if handBack {
                self.deliverRecording(result, existingRecordID: recordID)
            }
        }
        trimmers[controller.id] = controller
        controller.show()
    }

    /// Recordings land as a video card. The poster read is best-effort:
    /// a thumbnail failure must never cost the user the recording (the
    /// history record then has no thumbnail and 0×0 pixels — accepted).
    /// `existingRecordID` is the trim hand-back path: same record, no
    /// double insert.
    private func deliverRecording(_ result: RecordingResult, existingRecordID: UUID? = nil) {
        Task {
            var poster: VideoThumbnailer.Poster?
            do {
                poster = try await VideoThumbnailer.poster(for: result.url)
            } catch {
                log.error("poster generation failed: \(error)")
            }
            let recordID = existingRecordID ?? historyStore?.record(
                kind: .recording,
                capturedAt: result.startedAt,
                pixelWidth: poster?.firstFrame.width ?? 0,
                pixelHeight: poster?.firstFrame.height ?? 0,
                duration: result.duration,
                thumbnailSource: poster?.firstFrame
            )
            quickAccess.present(result, poster: poster, historyRecordID: recordID)
        }
    }

    func showOnboarding() {
        if onboardingController == nil {
            onboardingController = OnboardingWindowController(permissions: permissions)
        }
        onboardingController?.show()
    }
}
