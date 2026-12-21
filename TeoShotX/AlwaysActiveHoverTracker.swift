import AppKit
import SwiftUI

/// Hover detection that works in a never-key panel: an NSTrackingArea with
/// .activeAlways, which fires regardless of key/main status. SwiftUI's own
/// .onHover only tracks in the key window, so every floating panel surface
/// (webcam bubble, pins) uses this instead.
struct AlwaysActiveHoverTracker: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingView {
        TrackingView(onChange: onChange)
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {
        nsView.onChange = onChange
    }

    final class TrackingView: NSView {
        var onChange: (Bool) -> Void
        private var isInside = false

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            ))
        }

        /// Scrolling moves the view under a resting pointer, which sends no
        /// enter or exit: without this the hover sticks to the card that
        /// scrolled away. No-op for trackers outside a scroll view.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(
                self, name: NSView.boundsDidChangeNotification, object: nil
            )
            guard window != nil, let clipView = enclosingScrollView?.contentView else { return }
            clipView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(syncWithPointer),
                name: NSView.boundsDidChangeNotification, object: clipView
            )
        }

        @objc private func syncWithPointer() {
            guard let window else { return }
            let pointer = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            // Both: views don't clip by default, so visibleRect can exceed bounds.
            report(bounds.contains(pointer) && visibleRect.contains(pointer))
        }

        private func report(_ inside: Bool) {
            guard inside != isInside else { return }
            isInside = inside
            onChange(inside)
        }

        override func mouseEntered(with event: NSEvent) { report(true) }
        override func mouseExited(with event: NSEvent) { report(false) }
    }
}
