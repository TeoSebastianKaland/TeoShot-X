import AppKit
import SwiftUI
import TeoShotKit

/// The self-timer countdown: a centered glass card with a large numeral.
/// Runs one countdown; Esc cancels. The panel is torn down before the
/// capture fires AND its window ID rides the still-exclusion list — the
/// HUD can never appear in the shot it counts down to.
@MainActor
final class CountdownHUDController {
    private let timer: CountdownTimer
    private let panel: CountdownHUDPanel
    private var keyMonitor: Any?

    var windowID: CGWindowID? {
        CGWindowID(panel.windowNumber)
    }

    init(seconds: Int) {
        timer = CountdownTimer(seconds: seconds)
        panel = CountdownHUDPanel()
        panel.contentView = FirstMouseHostingView(rootView: CountdownHUDView(timer: timer))

        let screen = NSScreen.main ?? NSScreen.screens[0]
        let size = CGSize(width: 180, height: 180)
        panel.setFrame(CGRect(
            x: screen.visibleFrame.midX - size.width / 2,
            y: screen.visibleFrame.midY - size.height / 2,
            width: size.width, height: size.height
        ), display: false)
    }

    /// Shows the HUD, counts down, and tears down before returning —
    /// whatever happens next (the capture) sees a clean screen.
    /// Returns true when the timer fired, false on Esc.
    func run() async -> Bool {
        panel.orderFrontRegardless()
        panel.makeKey()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event } // Esc
            self?.timer.cancel()
            return nil
        }
        defer {
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
            panel.close()
        }
        return await timer.run()
    }
}

/// Non-activating but key-able, like the area-select overlay: Esc must
/// reach us without yanking the user's app to the front.
final class CountdownHUDPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
}

/// The glass card: a large monospaced numeral that steps down each second,
/// with the escape hint underneath.
private struct CountdownHUDView: View {
    var timer: CountdownTimer

    var body: some View {
        VStack(spacing: 6) {
            Text("\(timer.remaining)")
                .font(.system(size: 88, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .contentTransition(.numericText(countsDown: true))
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: timer.remaining)

            Text("esc to cancel")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(width: 180, height: 180)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(.white.opacity(0.15), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var cardBackground: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 28))
        } else {
            Color.clear.background(.ultraThinMaterial)
        }
    }
}
