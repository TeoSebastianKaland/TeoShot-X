import AppKit
import AVFoundation
import OSLog
import SwiftUI
import TeoShotKit

/// The on-screen webcam bubble shown while recording. It is IN the
/// recording by simply being on screen — no compositing pipeline — and is
/// excluded from still captures by window ID so it never leaks into
/// screenshots. Shape, size, and dragged position live in SettingsStore.
@MainActor
final class WebcamOverlayController {
    private let settings: SettingsStore
    private let feed = WebcamFeed()
    /// One layer for the feed's lifetime: SwiftUI re-evaluates the bubble
    /// body freely (hover, shape, size), and a preview layer recreated per
    /// evaluation detaches from the session and renders black.
    private lazy var previewLayer = feed.makePreviewLayer()
    private var panel: WebcamPanel?
    private var moveObserver: Any?
    private(set) var cameraState: WebcamBubbleState = .starting
    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "webcam")

    init(settings: SettingsStore) {
        self.settings = settings
    }

    /// The window stills must exclude; nil while the bubble is hidden.
    var windowID: CGWindowID? {
        panel.map { CGWindowID($0.windowNumber) }
    }

    /// Shows the bubble immediately (placeholder until the camera runs) and
    /// brings the feed up. Permission resolves inside the bubble rather than
    /// gating the recording: capture starts instantly, the first-run camera
    /// prompt appears alongside, and the feed attaches the moment it's
    /// granted. Denied leaves an honest "camera unavailable" placeholder.
    func show() {
        guard panel == nil else { return }
        let panel = WebcamPanel()
        self.panel = panel
        panel.contentView = FirstMouseHostingView(rootView: WebcamBubbleView(controller: self, settings: settings))
        layoutPanel()
        panel.orderFrontRegardless()
        observeMoves(of: panel)

        cameraState = CameraPermission.isAuthorized ? .starting : .awaitingPermission
        refreshContent()
        Task {
            guard await CameraPermission.request() else {
                log.error("webcam enabled but camera access not granted")
                cameraState = .unavailable
                refreshContent()
                return
            }
            do {
                try await feed.start()
                cameraState = .live
            } catch {
                log.error("webcam feed failed: \(error)")
                cameraState = .unavailable
            }
            refreshContent()
        }
    }

    func hide() {
        guard let panel else { return }
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
            self.moveObserver = nil
        }
        panel.close()
        self.panel = nil
        Task { await feed.stop() }
    }

    func sharedPreviewLayer() -> AVCaptureVideoPreviewLayer {
        previewLayer
    }

    func setShape(_ shape: WebcamShape) {
        settings.webcamShape = shape
        layoutPanel()
        refreshContent()
    }

    func setSize(_ size: WebcamSize) {
        settings.webcamSize = size
        layoutPanel()
        refreshContent()
    }

    /// Panel frame from settings: persisted origin (clamped back on screen
    /// after display changes) or the default corner. Resizing keeps the
    /// bubble's center where the user put it.
    private func layoutPanel() {
        guard let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let size = WebcamGeometry.dimensions(shape: settings.webcamShape, size: settings.webcamSize)
        let visible = screen.visibleFrame
        let origin: CGPoint
        if let stored = settings.webcamPosition {
            let previousSize = panel.frame.size
            let centered = CGPoint(
                x: stored.x + (previousSize.width - size.width) / 2,
                y: stored.y + (previousSize.height - size.height) / 2
            )
            origin = WebcamGeometry.clampedOrigin(centered, size: size, visibleFrame: visible)
            settings.webcamPosition = origin
        } else {
            origin = WebcamGeometry.defaultOrigin(size: size, visibleFrame: visible)
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true, animate: false)
    }

    /// SwiftUI re-reads settings observably, but the hosting view must be
    /// re-rooted for the panel's new frame to propagate cleanly on resize.
    private func refreshContent() {
        guard let panel else { return }
        panel.contentView = FirstMouseHostingView(rootView: WebcamBubbleView(controller: self, settings: settings))
    }

    private func observeMoves(of panel: WebcamPanel) {
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel else { return }
                self.settings.webcamPosition = panel.frame.origin
            }
        }
    }
}

enum WebcamBubbleState {
    case awaitingPermission
    case starting
    case live
    case unavailable
}

/// Borderless floating panel: above normal windows so the recording sees
/// it, draggable by its body, never steals focus.
final class WebcamPanel: NSPanel {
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
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
    }
}

/// The bubble itself: live preview (or placeholder) clipped to the chosen
/// shape, with a control strip that reveals on hover — shape toggle and
/// S/M/L size buttons. Every control writes through the controller so
/// changes persist and apply live.
private struct WebcamBubbleView: View {
    let controller: WebcamOverlayController
    var settings: SettingsStore

    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .bottom) {
            content
            if hovering {
                controls
                    .padding(.bottom, settings.webcamShape == .circle ? 18 : 10)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        // Explicit drag gesture instead of isMovableByWindowBackground —
        // the latter races SwiftUI buttons and eats quick clicks.
        .gesture(WindowDragGesture())
        .clipShape(bubbleShape)
        .overlay(bubbleShape.strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        // Not .onHover: SwiftUI's tracking area only fires in the KEY
        // window, and this panel is never key. An always-active tracker
        // sits behind the content instead.
        .background(
            AlwaysActiveHoverTracker { inside in
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    hovering = inside
                }
            }
        )
    }

    private var bubbleShape: AnyInsettableShape {
        settings.webcamShape == .circle
            ? AnyInsettableShape(Circle())
            : AnyInsettableShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private var content: some View {
        switch controller.cameraState {
        case .live:
            WebcamPreviewRepresentable(layer: controller.sharedPreviewLayer())
        case .awaitingPermission:
            placeholder(icon: "lock.shield", caption: "Waiting for camera access…")
        case .starting:
            placeholder(icon: "web.camera", caption: "Starting camera…")
        case .unavailable:
            placeholder(icon: "video.slash", caption: "Camera unavailable")
        }
    }

    private func placeholder(icon: String, caption: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.white.opacity(0.55))
            Text(caption)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(
                colors: [Color(white: 0.16), Color(white: 0.09)],
                startPoint: .top, endPoint: .bottom
            )
        )
    }

    private var controls: some View {
        HStack(spacing: 2) {
            controlButton(
                systemImage: "circle",
                active: settings.webcamShape == .circle,
                label: "Circle"
            ) { controller.setShape(.circle) }
            controlButton(
                systemImage: "rectangle",
                active: settings.webcamShape == .roundedRectangle,
                label: "Rounded rectangle"
            ) { controller.setShape(.roundedRectangle) }

            Divider().frame(height: 14).padding(.horizontal, 3)

            sizeButton("S", .small)
            sizeButton("M", .medium)
            sizeButton("L", .large)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(controlsBackground)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }

    @ViewBuilder
    private var controlsBackground: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: .capsule)
        } else {
            Color.clear.background(.ultraThinMaterial)
        }
    }

    private func controlButton(
        systemImage: String, active: Bool, label: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? Color.white : Color.white.opacity(0.5))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func sizeButton(_ title: String, _ size: WebcamSize) -> some View {
        Button {
            controller.setSize(size)
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(settings.webcamSize == size ? Color.white : Color.white.opacity(0.5))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(title) size")
        .accessibilityLabel("Size \(title)")
    }
}

/// Type-erased insettable shape so circle/rounded-rect share one clip +
/// strokeBorder path.
private struct AnyInsettableShape: InsettableShape {
    private let pathBuilder: @Sendable (CGRect, CGFloat) -> Path
    private var inset: CGFloat = 0

    init(_ shape: some InsettableShape) {
        pathBuilder = { @Sendable rect, inset in
            shape.inset(by: inset).path(in: rect)
        }
    }

    func path(in rect: CGRect) -> Path {
        pathBuilder(rect, inset)
    }

    func inset(by amount: CGFloat) -> AnyInsettableShape {
        var copy = self
        copy.inset += amount
        return copy
    }
}

/// Hover detection that works in a never-key panel: an NSTrackingArea with
/// .activeAlways, which fires regardless of key/main status.
private struct AlwaysActiveHoverTracker: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingView {
        TrackingView(onChange: onChange)
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {
        nsView.onChange = onChange
    }

    final class TrackingView: NSView {
        var onChange: (Bool) -> Void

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

        override func mouseEntered(with event: NSEvent) { onChange(true) }
        override func mouseExited(with event: NSEvent) { onChange(false) }
    }
}

/// Layer-hosting view for the AVCaptureVideoPreviewLayer.
private struct WebcamPreviewRepresentable: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer = layer
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
