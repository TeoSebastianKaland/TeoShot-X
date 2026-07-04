import AppKit
import SwiftUI
import TeoShotKit

/// Runs one window-pick session: an overlay per display, hover highlights
/// the window under the cursor, click captures it, Esc cancels. On pick
/// the panels STAY UP until the owner calls teardown() — the capture's
/// desktop-independent filter contains only the target window, so the
/// highlight chrome can't leak into the file.
@MainActor
final class WindowPickController {
    enum Outcome {
        case picked(PickableWindow)
        case cancelled
    }

    private var panels: [CaptureOverlayPanel] = []
    private var keyMonitor: Any?
    private var completion: ((Outcome) -> Void)?
    private(set) var isActive = false

    func begin(
        windows: [PickableWindow],
        completion: @escaping (Outcome) -> Void
    ) {
        guard !isActive else { return }
        isActive = true
        self.completion = completion

        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        let mouseCG = DisplayGeometry.cgGlobalPoint(
            fromAppKitGlobal: NSEvent.mouseLocation, primaryDisplayHeight: primaryHeight
        )
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID else { continue }
            let view = WindowPickView(
                windows: windows,
                displayBoundsCG: CGDisplayBounds(displayID),
                initialCursorCG: mouseCG,
                onPick: { [weak self] window in self?.finish(window) },
                onCancel: { [weak self] in self?.cancel() }
            )
            let panel = CaptureOverlayPanel(frame: screen.frame, content: view)
            panels.append(panel)
            panel.orderFrontRegardless()
        }
        panels.last?.makeKey()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event } // Esc
            self?.cancel()
            return nil
        }
    }

    private func finish(_ window: PickableWindow) {
        guard isActive else { return }
        freezeInput()
        let done = completion
        completion = nil
        done?(.picked(window))
    }

    func cancel() {
        guard isActive else { return }
        let done = completion
        teardown()
        done?(.cancelled)
    }

    /// Idempotent; also the post-capture cleanup entry point.
    func teardown() {
        isActive = false
        completion = nil
        freezeInput()
        panels.forEach { $0.close() }
        panels.removeAll()
    }

    private func freezeInput() {
        panels.forEach { $0.ignoresMouseEvents = true }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}
