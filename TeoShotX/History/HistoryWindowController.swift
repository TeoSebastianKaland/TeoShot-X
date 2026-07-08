import AppKit
import SwiftUI
import TeoShotKit

/// Hosts the history browser in a controller-owned NSWindow (the app's
/// window pattern — SwiftUI Window scenes aren't usable from an LSUIElement
/// app). One instance for the app's lifetime; every show() re-reads the
/// store so the grid reflects the ledger as of open.
@MainActor
final class HistoryWindowController {
    private let window: NSWindow
    private let model: HistoryBrowserModel

    init(store: CaptureHistoryStore?) {
        model = HistoryBrowserModel(store: store)
        window = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "History"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 400)
        window.contentViewController = NSHostingController(rootView: HistoryView(model: model))
        window.setContentSize(NSSize(width: 760, height: 540))
        window.center()
    }

    func show() {
        model.refresh()
        // Cooperative activation (macOS 14+) denies a plain activate() for
        // a background LSUIElement app; without the force the window can't
        // become key. Same rationale as the editor window.
        NSRunningApplication.current.activate(options: [.activateIgnoringOtherApps])
        window.makeKeyAndOrderFront(nil)
    }
}
