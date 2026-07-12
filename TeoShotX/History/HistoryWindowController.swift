import AppKit
import SwiftUI
import TeoShotKit

/// Hosts the history browser in a controller-owned NSWindow (the app's
/// window pattern — SwiftUI Window scenes aren't usable from an LSUIElement
/// app). One instance for the app's lifetime; every show() re-reads the
/// store, and while the window is visible it live-refreshes on the store's
/// didChange notification (S9) — no work while hidden.
@MainActor
final class HistoryWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: HistoryBrowserModel
    private let store: CaptureHistoryStore?
    private var storeObserver: NSObjectProtocol?
    /// Collapses notification bursts (a capture posts prune + insert
    /// back-to-back) into one refresh on the next run-loop turn, which
    /// also keeps the refresh out of the mutating event cycle.
    private var needsRefresh = false

    /// Edit-from-history, forwarded to the browse model (mirrors
    /// quickAccess.annotateHandler): AppDelegate opens the one editor.
    var editHandler: ((CaptureResult) -> Void)? {
        get { model.editHandler }
        set { model.editHandler = newValue }
    }

    init(store: CaptureHistoryStore?, settings: SettingsStore) {
        self.store = store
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
        window.contentViewController = NSHostingController(
            rootView: HistoryView(model: model, settings: settings)
        )
        window.setContentSize(NSSize(width: 760, height: 540))
        window.center()
        super.init()
        window.delegate = self
    }

    func show() {
        // Invariant: showing History always lands on the grid. The close
        // path clears the preview too; this guards the invariant even if
        // a future path skips windowWillClose.
        model.closePreview()
        model.refresh()
        subscribeToStore()
        // Cooperative activation (macOS 14+) denies a plain activate() for
        // a background LSUIElement app; without the force the window can't
        // become key. Same rationale as the editor window.
        NSRunningApplication.current.activate(options: [.activateIgnoringOtherApps])
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Live refresh (subscribed only while the window is visible)

    private func subscribeToStore() {
        guard storeObserver == nil, let store else { return }
        storeObserver = NotificationCenter.default.addObserver(
            forName: CaptureHistoryStore.didChangeNotification,
            object: store,
            queue: .main
        ) { [weak self] _ in
            // The store is @MainActor and posts from it; queue .main keeps
            // delivery there too.
            MainActor.assumeIsolated {
                self?.scheduleRefresh()
            }
        }
    }

    private func scheduleRefresh() {
        guard !needsRefresh else { return }
        needsRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.needsRefresh = false
            self.model.refresh()
        }
    }

    func windowWillClose(_ notification: Notification) {
        // The preview is browse-session state and the session ends with
        // the window: the hosting view (and its tree) survives a close,
        // so anything not cleared HERE is resurrected on the next show().
        model.closePreview()
        if let storeObserver {
            NotificationCenter.default.removeObserver(storeObserver)
            self.storeObserver = nil
        }
    }
}
