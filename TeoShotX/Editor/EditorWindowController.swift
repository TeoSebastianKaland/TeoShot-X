import AppKit
import OSLog
import SwiftUI
import TeoShotKit

/// One annotation editor window. Controller-owned NSWindow (the app's
/// window pattern); multiple editors can be open at once. Keyboard is
/// handled with a window-scoped key monitor because an LSUIElement app
/// has no main menu to supply ⌘Z/⌘W equivalents.
@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate {
    let id = UUID()
    var onClose: ((UUID) -> Void)?

    private let session: EditorSession
    private let uiState = EditorUIState()
    private let settings: SettingsStore
    private let window: NSWindow
    private var keyMonitor: Any?
    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "editor")

    init(result: CaptureResult, settings: SettingsStore) {
        self.session = EditorSession(result: result)
        self.settings = settings

        let fileName = FilenameTemplateRenderer.render(
            settings.fileNamingTemplate, date: result.capturedAt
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
            onCopy: { [weak self] in self?.copyFlattened() }
        )
        // First-mouse so drawing works immediately even when the window
        // isn't key (macOS 26 cooperative activation can leave it that way).
        window.contentView = FirstMouseHostingView(rootView: view)
        window.delegate = self
        sizeToCapture(result)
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
                window.close()
            } catch {
                log.error("editor save failed: \(error)")
            }
        }
    }

    private func copyFlattened() {
        guard let flattened = session.flattened() else { return }
        CapturePasteboard.write(flattened)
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

    private func sizeToCapture(_ result: CaptureResult) {
        let toolbarHeight: CGFloat = 56
        let visible = window.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let maxContent = CGSize(width: visible.width * 0.85, height: visible.height * 0.85)
        let fit = min(
            1,
            maxContent.width / result.pointSize.width,
            (maxContent.height - toolbarHeight) / result.pointSize.height
        )
        window.setContentSize(NSSize(
            width: max(result.pointSize.width * fit, window.minSize.width),
            height: max(result.pointSize.height * fit + toolbarHeight, window.minSize.height)
        ))
    }

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        onClose?(id)
    }
}
