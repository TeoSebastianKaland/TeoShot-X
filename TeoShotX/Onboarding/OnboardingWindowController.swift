import AppKit
import SwiftUI
import TeoShotKit

/// Hosts the onboarding view in an NSWindow. SwiftUI Window scenes can't be
/// conditionally presented at launch from an LSUIElement app, so this is
/// deliberate AppKit interop per the architecture contract.
@MainActor
final class OnboardingWindowController {
    private let window: NSWindow

    init(permissions: PermissionsModel) {
        let window = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.title = "Welcome to TeoShot X"
        window.contentViewController = NSHostingController(
            rootView: OnboardingView(permissions: permissions) { [weak window] in
                window?.close()
            }
        )
        self.window = window
    }

    func show() {
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}
