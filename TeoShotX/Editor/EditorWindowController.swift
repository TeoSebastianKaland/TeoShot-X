import AppKit
import OSLog
import SwiftUI
import TeoShotKit

/// What an editor session produced when its window closed. AppDelegate maps
/// this back to the Quick Access stack / history — the editor never touches
/// either directly (Kit/app boundary, mirroring the trim hand-back).
enum EditorOutcome {
    /// Done: annotations baked; the flattened image returns to the stack.
    case done(CaptureResult)
    /// Saved to disk and closed; resolves the card's record to `.saved`.
    /// Carries the flattened result too, so an unbound (history-originated)
    /// editor can mint its new record — card-bound editors ignore it.
    case saved(URL, CaptureResult)
    /// Closed without Done: the original, un-annotated card returns
    /// unchanged. Nil for a disk-opened project — there was no card.
    case cancelled(original: CaptureResult?)
}

/// One annotation editor window. Controller-owned NSWindow (the app's
/// window pattern); multiple editors can be open at once. Keyboard is
/// handled with a window-scoped key monitor because an LSUIElement app
/// has no main menu to supply ⌘Z/⌘W equivalents.
@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate {
    let id = UUID()
    /// Editors-dict cleanup; always fires on window close.
    var onClose: ((UUID) -> Void)?
    /// The session's single outcome — fires exactly once. AppDelegate routes
    /// it to the stack (done/cancelled) or history (saved), mirroring the
    /// trim hand-back. Cancel (title-bar close / ⌘W without Done) reports
    /// `.cancelled` from `windowWillClose`.
    var onFinish: ((EditorOutcome) -> Void)?

    private let session: EditorSession
    private let uiState = EditorUIState()
    private let settings: SettingsStore
    private let window: NSWindow
    /// The un-annotated capture this editor opened on, handed back verbatim
    /// on cancel so the source card returns unchanged. Nil for a project
    /// reopened from disk (no originating card).
    private let originalResult: CaptureResult?
    /// Guards the single-outcome contract: once an exit is chosen, the
    /// window's own close must not also report a cancel.
    private var closingHandled = false
    private var keyMonitor: Any?
    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "editor")

    convenience init(result: CaptureResult, settings: SettingsStore) {
        self.init(
            session: EditorSession(result: result),
            settings: settings,
            originalResult: result
        )
    }

    init(session: EditorSession, settings: SettingsStore, originalResult: CaptureResult? = nil) {
        self.session = session
        self.settings = settings
        self.originalResult = originalResult

        let fileName = FilenameTemplateRenderer.render(
            settings.fileNamingTemplate, date: session.capturedAt
        )
        window = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = fileName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 380)

        super.init()

        let view = EditorView(
            session: session,
            ui: uiState,
            onSave: { [weak self] in self?.saveAndClose() },
            onCopy: { [weak self] in self?.copyFlattened() },
            onSaveProject: { [weak self] in self?.saveProject() },
            onDone: { [weak self] in self?.done() }
        )
        // First-mouse so drawing works immediately even when the window
        // isn't key (macOS 26 cooperative activation can leave it that way).
        window.contentView = FirstMouseHostingView(rootView: view)
        window.delegate = self
        sizeToContent(pointSize: session.document.pointSize)
        window.center()
        installKeyMonitor()
    }

    func show() {
        // Cooperative activation (macOS 14+) denies a plain activate() for
        // a background LSUIElement app, leaving the editor unable to become
        // key — text entry would land in the previous app. Force it.
        NSRunningApplication.current.activate(options: [.activateIgnoringOtherApps])
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Actions

    /// Bake the annotations and hand the flattened image back to the stack
    /// as a card. Reuses the exact export flatten — no second render path.
    private func done() {
        guard let flattened = session.flattened() else {
            log.error("editor flatten failed")
            return
        }
        finish(.done(flattened))
    }

    private func saveAndClose() {
        guard let flattened = session.flattened() else {
            log.error("editor flatten failed")
            return
        }
        let options = settings.saveOptions
        Task {
            do {
                let url = try await Task.detached {
                    try CaptureSaver().save(flattened, options: options)
                }.value
                log.info("editor saved: \(url.path)")
                // Resolve the card's record to .saved (the disposition the
                // editor could not reach before it carried the record).
                finish(.saved(url, flattened))
            } catch {
                log.error("editor save failed: \(error)")
            }
        }
    }

    /// Mid-session clipboard action: copies the current flattened state and
    /// leaves the window open. Never resolves the record.
    private func copyFlattened() {
        guard let flattened = session.flattened() else { return }
        CapturePasteboard.write(flattened)
    }

    /// Reports the session's single outcome and closes the window. The guard
    /// stops the ensuing `windowWillClose` from also reporting a cancel.
    private func finish(_ outcome: EditorOutcome) {
        guard !closingHandled else { return }
        closingHandled = true
        onFinish?(outcome)
        window.close()
    }

    private func saveProject() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [ProjectFile.contentType]
        panel.directoryURL = settings.saveLocation
        panel.nameFieldStringValue = window.title + "." + ProjectFile.fileExtension
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                try self.session.saveProject(to: url)
                self.log.info("project saved: \(url.path)")
            } catch {
                self.log.error("project save failed: \(error)")
            }
        }
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            let command = event.modifierFlags.contains(.command)
            let shift = event.modifierFlags.contains(.shift)

            // While a text field is capturing input, only window-level
            // commands pass through here.
            if !self.uiState.isEditingText {
                switch event.keyCode {
                case 51, 117: // Delete, forward delete
                    if let selectedID = self.uiState.selectedID {
                        self.session.perform { $0.remove(id: selectedID) }
                        self.uiState.selectedID = nil
                        return nil
                    }
                case 53: // Esc: drop selection
                    if self.uiState.selectedID != nil {
                        self.uiState.selectedID = nil
                        return nil
                    }
                default:
                    break
                }
            }

            switch (event.charactersIgnoringModifiers, command, shift) {
            case ("z", true, false):
                self.session.undo()
                return nil
            case ("z", true, true), ("Z", true, true):
                self.session.redo()
                return nil
            case ("s", true, false):
                self.saveAndClose()
                return nil
            case ("w", true, false):
                self.window.performClose(nil)
                return nil
            default:
                return event
            }
        }
    }

    // MARK: Window lifecycle

    private func sizeToContent(pointSize: CGSize) {
        let toolbarHeight: CGFloat = 56
        let visible = window.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let maxContent = CGSize(width: visible.width * 0.85, height: visible.height * 0.85)
        let fit = min(
            1,
            maxContent.width / pointSize.width,
            (maxContent.height - toolbarHeight) / pointSize.height
        )
        window.setContentSize(NSSize(
            width: max(pointSize.width * fit, window.minSize.width),
            height: max(pointSize.height * fit + toolbarHeight, window.minSize.height)
        ))
    }

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        // A close that no exit handled is a cancel: the original card
        // returns unchanged (nil original = disk project, nothing to hand
        // back). Fires once, before the editors-dict cleanup.
        if !closingHandled {
            closingHandled = true
            onFinish?(.cancelled(original: originalResult))
        }
        onClose?(id)
    }
}
