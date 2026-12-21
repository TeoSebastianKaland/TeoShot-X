import AppKit
import OSLog
import SwiftUI
import TeoShotKit

/// All floating pins. Owns their controllers and exposes the window IDs
/// the still-capture exclusion list needs — pinned captures never leak
/// into new screenshots, but recordings include them (on-screen = recorded).
@Observable @MainActor
final class PinsController {
    private let settings: SettingsStore
    private var pins: [UUID: PinWindowController] = [:]
    /// Total pins ever shown, drives cascade placement.
    private var cascadeIndex = 0

    /// Set by the app delegate; puts a pin's capture back on the Quick
    /// Access stack with the history record it was pinned from.
    var returnHandler: ((CaptureResult, UUID?) -> Void)?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    var windowIDs: [CGWindowID] {
        pins.values.compactMap(\.windowID)
    }

    func pin(_ result: CaptureResult, historyRecordID: UUID?) {
        let controller = PinWindowController(
            result: result, settings: settings, cascadeIndex: cascadeIndex
        )
        cascadeIndex += 1
        controller.onClose = { [weak self] id in
            self?.pins[id] = nil
            if self?.pins.isEmpty == true { self?.cascadeIndex = 0 }
        }
        controller.onDone = { [weak self] in
            self?.returnHandler?(result, historyRecordID)
        }
        pins[controller.id] = controller
        controller.show()
    }
}

/// Per-pin action confirmation ("Saved" / "Copied"): a message the pin
/// shows centered for a beat, then fades. Pin-local on purpose — the
/// screen-level ToastController anchors at the bottom of the screen, which
/// with several pins wouldn't say WHICH one acted.
@Observable @MainActor
final class PinFeedback {
    private(set) var message: String?
    private var clearTask: Task<Void, Never>?

    func flash(_ text: String) {
        clearTask?.cancel()
        message = text
        clearTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.message = nil
        }
    }
}

/// One pinned capture: a never-key floating panel showing the bitmap at
/// point size, draggable, with hover chrome (Copy / Save / Done / Close).
/// Done hands the capture back to the stack; Close is final.
@MainActor
final class PinWindowController {
    let id = UUID()
    var onClose: ((UUID) -> Void)?
    /// Fires after the pin has closed itself, when the user chose Done.
    var onDone: (() -> Void)?

    private let result: CaptureResult
    private let settings: SettingsStore
    private let panel: PinPanel
    private let feedback = PinFeedback()
    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "pins")

    var windowID: CGWindowID? {
        CGWindowID(panel.windowNumber)
    }

    init(result: CaptureResult, settings: SettingsStore, cascadeIndex: Int) {
        self.result = result
        self.settings = settings
        panel = PinPanel()

        let screen = NSScreen.main ?? NSScreen.screens[0]
        let frame = PinGeometry.initialFrame(
            imagePointSize: result.pointSize,
            visibleFrame: screen.visibleFrame,
            index: cascadeIndex
        )
        panel.setFrame(frame, display: false)
        // Resize floor: a pin shrunk to a sliver is unfindable. Aspect lock
        // keeps edge-resizes proportional to the capture, so the clear
        // panel never grows invisible letterbox margins around the image.
        panel.minSize = NSSize(width: 120, height: 90)
        panel.contentAspectRatio = frame.size
        panel.contentView = FirstMouseHostingView(rootView: PinView(
            image: NSImage(cgImage: result.image, size: result.pointSize),
            feedback: feedback,
            onCopy: { [weak self] in self?.copy() },
            onSave: { [weak self] in self?.save() },
            onDone: { [weak self] in self?.done() },
            onClose: { [weak self] in self?.close() },
            onResizeDrag: { [weak self] translation, ended in
                self?.resizeDrag(translation: translation, ended: ended)
            }
        ))
    }

    /// The grip's live resize. A borderless panel has no frame region, so
    /// AppKit's .resizable edge bands never engage — the hover grip drives
    /// the frame instead. Bottom-right grip semantics: the top-left corner
    /// stays anchored; aspect is locked to the capture; floor matches
    /// panel.minSize.
    private var resizeAnchor: CGRect?
    private func resizeDrag(translation: CGSize, ended: Bool) {
        let anchor = resizeAnchor ?? panel.frame
        resizeAnchor = anchor
        let aspect = anchor.width / anchor.height
        var width = max(120, anchor.width + translation.width)
        var height = width / aspect
        if height < 90 {
            height = 90
            width = height * aspect
        }
        let origin = CGPoint(
            x: anchor.origin.x,
            y: anchor.origin.y + anchor.height - height
        )
        panel.setFrame(
            CGRect(origin: origin, size: CGSize(width: width, height: height)),
            display: true
        )
        if ended { resizeAnchor = nil }
    }

    func show() {
        panel.orderFrontRegardless()
    }

    private func copy() {
        CapturePasteboard.write(result)
        feedback.flash("Copied")
    }

    private func save() {
        let options = settings.saveOptions
        let result = result
        Task {
            do {
                let url = try await Task.detached {
                    try CaptureSaver().save(result, options: options)
                }.value
                log.info("pin saved: \(url.lastPathComponent)")
                feedback.flash("Saved")
            } catch {
                log.error("pin save failed: \(error)")
            }
        }
    }

    private func done() {
        close()
        onDone?()
    }

    private func close() {
        panel.close()
        onClose?(id)
    }
}

/// Same discipline as the Quick Access panel: floats above normal windows,
/// joins all Spaces, can never become key — pinning a reference image must
/// not steal focus from the work it's referenced against.
final class PinPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            // .resizable on a borderless panel = edge-drag resizing; the
            // WindowDragGesture body-drag is untouched (edges vs interior).
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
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

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The pin surface: the capture with a hairline border and a hover-revealed
/// glass control strip. Drag anywhere via WindowDragGesture (the
/// movable-by-background shortcut eats button clicks — panel trap #2).
private struct PinView: View {
    let image: NSImage
    var feedback: PinFeedback
    let onCopy: () -> Void
    let onSave: () -> Void
    let onDone: () -> Void
    let onClose: () -> Void
    /// Translation in points (down/right positive) + whether the drag ended.
    let onResizeDrag: (CGSize, Bool) -> Void

    @State private var hovering = false

    var body: some View {
        ZStack {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
            if let message = feedback.message {
                confirmation(message)
                    .frame(maxHeight: .infinity, alignment: .center)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        // The controls float over the image instead of sizing it: as a ZStack
        // child their minimum size became the window's, and a small pin grew
        // the moment the pointer touched it. The floor is for sliver-thin
        // pins only, which can't show the strip at all without it.
        .frame(minHeight: hovering ? 42 : nil)
        .overlay(alignment: .bottom) {
            if hovering {
                controls
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: feedback.message)
        .gesture(WindowDragGesture())
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
        )
        .overlay(alignment: .bottomTrailing) {
            if hovering {
                resizeGrip
                    .padding(5)
                    .transition(.opacity)
            }
        }
        .background(
            AlwaysActiveHoverTracker { inside in
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    hovering = inside
                }
            }
        )
        // Greedy root: sizeThatFits(proposal) == proposal, ALWAYS. With the
        // aspect-fitted Image as the root, any capture whose fitted size
        // rounds off the panel frame by a fraction of a point makes the view
        // graph disagree with the hosting bounds every constraints pass —
        // AppKit's pass budget then throws ("more Update Constraints in
        // Window passes than there are views in the window"), killing the
        // app (S8 Bug A: tall window/scrolling captures). Agreeing with any
        // proposal ends the loop for every image and panel size; the image
        // still aspect-fits inside.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Done is labeled, like the editor's, whenever it fits. The icon row
    /// still fits a pin at its minimum width; the column is for tall
    /// scrolling captures, which pin at well under that. Only a pin with
    /// room beside the resize grip keeps the strip level with it; on the
    /// rest the strip sits above, so the grip never covers a button.
    private var controls: some View {
        let gripReach: CGFloat = 32
        let aboveGrip: CGFloat = 20
        return ViewThatFits(in: .horizontal) {
            strip(HStackLayout(spacing: 1), labelsDone: true)
                .padding(.horizontal, gripReach)
            strip(HStackLayout(spacing: 1), labelsDone: true)
                .padding(.bottom, aboveGrip)
            strip(HStackLayout(spacing: 1), labelsDone: false)
                .padding(.bottom, aboveGrip)
            strip(VStackLayout(spacing: 1), labelsDone: false, isColumn: true)
                .padding(.bottom, aboveGrip)
        }
    }

    private func strip(
        _ layout: some Layout, labelsDone: Bool, isColumn: Bool = false
    ) -> some View {
        layout {
            controlButton("Copy", systemImage: "doc.on.doc", action: onCopy)
            controlButton("Save", systemImage: "square.and.arrow.down", action: onSave)
            controlButton(
                "Done", systemImage: "checkmark", showsLabel: labelsDone,
                help: "Send back to Quick Access", action: onDone
            )
            Divider()
                .frame(width: isColumn ? 14 : nil, height: isColumn ? nil : 14)
                .padding(isColumn ? .vertical : .horizontal, 3)
            controlButton("Close", systemImage: "xmark", action: onClose)
        }
        .fixedSize()
        .padding(.horizontal, 5)
        .padding(.vertical, 5)
        .background(scrim)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }

    /// "Saved" / "Copied": centered, same visual language as the chrome,
    /// never intercepts the mouse.
    private func confirmation(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
            Text(message)
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(scrim)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        .allowsHitTesting(false)
    }

    /// Dark translucent backing under the white glyphs: blur keeps it
    /// native, the black layer guarantees contrast — bare glass vanished
    /// over light content (the chrome was white-on-white on a white window).
    private var scrim: some View {
        Color.black.opacity(0.45).background(.ultraThinMaterial)
    }

    /// Bottom-right resize grip. A borderless panel gets no AppKit edge
    /// bands, so this is THE resize affordance. High-priority so the
    /// window-drag gesture can't claim the grab.
    private var resizeGrip: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(scrim)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { onResizeDrag($0.translation, false) }
                    .onEnded { onResizeDrag($0.translation, true) }
            )
            .help("Resize")
            .accessibilityLabel("Resize")
    }

    private func controlButton(
        _ label: String, systemImage: String, showsLabel: Bool = false,
        help: String? = nil, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                if showsLabel { Text(label) }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, showsLabel ? 7 : 0)
            .frame(minWidth: 24, minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help ?? label)
        .accessibilityLabel(label)
    }
}
