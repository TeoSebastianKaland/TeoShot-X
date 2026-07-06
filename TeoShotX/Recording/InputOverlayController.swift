import AppKit
import OSLog
import SwiftUI
import TeoShotKit

/// Click ripples + keystroke HUD shown while recording. A listen-only
/// CGEventTap runs ONLY during a recording with an overlay enabled; the
/// overlay panels are in the recording by being on screen (webcam
/// precedent) and window-ID-excluded from stills. Missing Input Monitoring
/// degrades honestly: prompt once, record without overlays.
@MainActor
final class InputOverlayController {
    private let rippleModel = RippleModel()
    private let hudModel = KeystrokeHUDModel()
    private var ripplePanel: NSPanel?
    private var hudPanel: NSPanel?
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// Kept strong while the tap lives; the tap callback holds it unretained.
    private var relay: InputEventRelay?
    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "inputoverlay")

    /// The windows stills must exclude while the overlays are up.
    var windowIDs: [CGWindowID] {
        [ripplePanel, hudPanel].compactMap { $0 }.map { CGWindowID($0.windowNumber) }
    }

    func start(showClicks: Bool, showKeystrokes: Bool) {
        guard showClicks || showKeystrokes else { return }
        guard InputMonitoringPermission.isGranted else {
            // Fires the one-time TCC prompt; this recording proceeds
            // without overlays (a fresh grant needs an app relaunch).
            InputMonitoringPermission.request()
            log.error("input overlays enabled but Input Monitoring not granted; recording without them")
            return
        }
        guard tap == nil, let screen = NSScreen.main ?? NSScreen.screens.first else { return }

        if showClicks {
            let panel = makeOverlayPanel()
            panel.setFrame(screen.frame, display: false)
            panel.contentView = NSHostingView(rootView: RippleOverlayView(model: rippleModel))
            panel.orderFrontRegardless()
            ripplePanel = panel
        }
        if showKeystrokes {
            let panel = makeOverlayPanel()
            let size = CGSize(width: 420, height: 76)
            panel.setFrame(CGRect(
                x: screen.visibleFrame.midX - size.width / 2,
                y: screen.visibleFrame.minY + 110,
                width: size.width, height: size.height
            ), display: false)
            panel.contentView = NSHostingView(rootView: KeystrokeHUDView(model: hudModel))
            panel.orderFrontRegardless()
            hudPanel = panel
        }
        installTap(clicks: showClicks, keys: showKeystrokes, screen: screen)
    }

    func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            self.runLoopSource = nil
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            self.tap = nil
        }
        relay = nil
        ripplePanel?.close()
        ripplePanel = nil
        hudPanel?.close()
        hudPanel = nil
        rippleModel.reset()
        hudModel.reset()
    }

    private func makeOverlayPanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        return panel
    }

    private func installTap(clicks: Bool, keys: Bool, screen: NSScreen) {
        var mask: CGEventMask = 0
        if clicks {
            mask |= (1 << CGEventType.leftMouseDown.rawValue)
                | (1 << CGEventType.rightMouseDown.rawValue)
                | (1 << CGEventType.otherMouseDown.rawValue)
        }
        if keys {
            mask |= (1 << CGEventType.keyDown.rawValue)
        }

        let relay = InputEventRelay { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event, screenFrame: screen.frame)
            }
        }
        self.relay = relay
        let userInfo = Unmanaged.passUnretained(relay).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, cgEvent, userInfo in
                if let userInfo {
                    let relay = Unmanaged<InputEventRelay>.fromOpaque(userInfo).takeUnretainedValue()
                    relay.deliver(type: type, event: cgEvent)
                }
                return Unmanaged.passUnretained(cgEvent)
            },
            userInfo: userInfo
        ) else {
            self.relay = nil
            log.error("event tap creation failed despite granted permission")
            return
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func handle(_ event: RelayedEvent, screenFrame: CGRect) {
        switch event {
        case .click(let globalTopLeft):
            // CGEvent locations are global top-left; the ripple panel view
            // is top-left over the main screen.
            rippleModel.add(at: CGPoint(
                x: globalTopLeft.x - screenFrame.minX,
                y: globalTopLeft.y
            ))
        case .keyDown(let keyCode, let flags):
            hudModel.show(KeystrokeFormatter.display(
                keyCode: keyCode,
                modifiers: KeystrokeFormatter.modifiers(from: flags)
            ))
        }
    }
}

/// What the tap callback forwards, decoded off the CGEvent on the tap
/// thread so the main actor only sees values.
private enum RelayedEvent {
    case click(CGPoint)
    case keyDown(UInt32, CGEventFlags)
}

/// Bridges the C tap callback to Swift. @unchecked: the handler closure is
/// immutable and the class carries no other state.
private final class InputEventRelay: @unchecked Sendable {
    private let handler: (RelayedEvent) -> Void

    init(handler: @escaping (RelayedEvent) -> Void) {
        self.handler = handler
    }

    func deliver(type: CGEventType, event: CGEvent) {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            handler(.click(event.location))
        case .keyDown:
            let keyCode = UInt32(event.getIntegerValueField(.keyboardEventKeycode))
            handler(.keyDown(keyCode, event.flags))
        default:
            break
        }
    }
}

// MARK: - Ripples

@Observable @MainActor
final class RippleModel {
    struct Ripple: Identifiable, Equatable {
        let id = UUID()
        let center: CGPoint
    }

    private(set) var ripples: [Ripple] = []

    func add(at point: CGPoint) {
        let ripple = Ripple(center: point)
        ripples.append(ripple)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            self?.ripples.removeAll { $0.id == ripple.id }
        }
    }

    func reset() { ripples.removeAll() }
}

/// One expanding, fading ring per click.
private struct RippleOverlayView: View {
    var model: RippleModel

    var body: some View {
        ZStack {
            ForEach(model.ripples) { ripple in
                RippleRing()
                    .position(ripple.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

private struct RippleRing: View {
    @State private var expanded = false

    var body: some View {
        Circle()
            .strokeBorder(Color.accentColor.opacity(expanded ? 0 : 0.9), lineWidth: 3)
            .background(Circle().fill(Color.accentColor.opacity(expanded ? 0 : 0.18)))
            .frame(width: 44, height: 44)
            .scaleEffect(expanded ? 1.9 : 0.45)
            .onAppear {
                withAnimation(.easeOut(duration: 0.55)) { expanded = true }
            }
    }
}

// MARK: - Keystroke HUD

@Observable @MainActor
final class KeystrokeHUDModel {
    private(set) var text: String?
    private var clearTask: Task<Void, Never>?

    func show(_ chord: String) {
        text = chord
        clearTask?.cancel()
        clearTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { return }
            self?.text = nil
        }
    }

    func reset() {
        clearTask?.cancel()
        text = nil
    }
}

/// Glass capsule with the latest chord in large rounded type — the same
/// design language as the toast and countdown HUD.
private struct KeystrokeHUDView: View {
    var model: KeystrokeHUDModel

    var body: some View {
        ZStack {
            if let text = model.text {
                Text(text)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(hudBackground)
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 1))
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: model.text)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var hudBackground: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: .capsule)
        } else {
            Color.clear.background(.ultraThinMaterial)
        }
    }
}
