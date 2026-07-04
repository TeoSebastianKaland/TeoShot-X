import AppKit
import SwiftUI

/// Full-screen borderless overlay for capture modes (area selection,
/// window pick). Non-activating so invoking capture never steals focus
/// from the frontmost app, but key so Esc reaches us.
final class CaptureOverlayPanel: NSPanel {
    init(frame: CGRect, content: some View) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        isMovable = false
        contentView = NSHostingView(rootView: content)
    }

    override var canBecomeKey: Bool { true }
}
