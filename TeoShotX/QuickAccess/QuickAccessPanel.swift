import AppKit
import SwiftUI

/// Hosting view that accepts the first click. The panel is never key, so
/// without this the initial mouseDown would be swallowed as window
/// activation and buttons/drags would need a second click.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Host window for the Quick Access Overlay. Floats above normal windows,
/// joins all Spaces, and can NEVER become key — the frontmost app keeps
/// focus no matter what the user does with the cards.
final class QuickAccessPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovable = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
