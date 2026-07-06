import AppKit
import SwiftUI
import TeoShotKit

/// Runs one area-selection session: an overlay panel per display, Esc to
/// cancel, drag to select. On selection the panels STAY UP until the owner
/// calls teardown() — the capture excludes them by window ID, which is
/// what keeps the saved image clean, so there is no teardown/capture race.
@MainActor
final class AreaSelectionController {
    struct Selection {
        let displayID: CGDirectDisplayID
        /// Display-local, top-left origin, whole points.
        let sourceRect: CGRect
        let excludedWindowIDs: [CGWindowID]
    }

    enum Outcome {
        case selected(Selection)
        case cancelled
    }

    private var panels: [CaptureOverlayPanel] = []
    private var keyMonitor: Any?
    private var completion: ((Outcome) -> Void)?
    private var cursorPushed = false
    private(set) var isActive = false

    func begin(
        backdrops: [CGDirectDisplayID: CaptureResult],
        frozen: Bool = false,
        completion: @escaping (Outcome) -> Void
    ) {
        guard !isActive else { return }
        isActive = true
        self.completion = completion

        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID else { continue }
            let frame = screen.frame
            let frames = [frame]
            let initialCursor: CGPoint? =
                DisplayGeometry.frameIndex(containing: mouse, frames: frames) != nil
                    ? DisplayGeometry.topLeftLocalPoint(fromGlobal: mouse, screenFrame: frame)
                    : nil
            let view = AreaSelectionView(
                backdrop: backdrops[displayID]?.image,
                displayScale: backdrops[displayID]?.scale ?? screen.backingScaleFactor,
                frozen: frozen,
                initialCursor: initialCursor,
                onSelect: { [weak self] viewRect in
                    self?.finish(displayID: displayID, viewRect: viewRect)
                },
                onCancel: { [weak self] in self?.cancel() }
            )
            let panel = CaptureOverlayPanel(frame: frame, content: view)
            panels.append(panel)
            panel.orderFrontRegardless()
        }
        panels.last?.makeKey()

        NSCursor.crosshair.push()
        cursorPushed = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event } // Esc
            self?.cancel()
            return nil
        }
    }

    private func finish(displayID: CGDirectDisplayID, viewRect: CGRect) {
        guard isActive else { return }
        let selection = Selection(
            displayID: displayID,
            sourceRect: viewRect,
            excludedWindowIDs: panels.map { CGWindowID($0.windowNumber) }
        )
        freezeInput()
        let done = completion
        completion = nil
        done?(.selected(selection))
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
        if cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
        panels.forEach { $0.close() }
        panels.removeAll()
    }

    /// Selection is made: stop reacting to input while the capture runs.
    private func freezeInput() {
        panels.forEach { $0.ignoresMouseEvents = true }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }
}
