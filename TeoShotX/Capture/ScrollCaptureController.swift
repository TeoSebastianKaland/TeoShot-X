import AppKit
import OSLog
import SwiftUI
import TeoShotKit

/// Drives one scrolling capture: region select (reused overlay) → glass
/// control chip beside the region → SCK region feed at ~8fps into the
/// stitching session → stop (chip button or ⌥⇧8 toggle) → tall
/// CaptureResult to the delivery pipeline.
@MainActor
final class ScrollCaptureController {
    enum Phase { case idle, selecting, capturing }
    private(set) var phase: Phase = .idle

    /// Set by the app delegate.
    var deliver: ((CaptureResult, StitchResult) -> Void)?
    var stillExclusions: (() -> [CGWindowID])?

    private var areaSelection: AreaSelectionController?
    private var session: ScrollCaptureSession?
    private var chipPanel: NSPanel?
    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "scrollcapture")

    /// The chip window, excluded from stills and from the scroll feed
    /// itself (the region may abut it).
    var windowID: CGWindowID? {
        chipPanel.map { CGWindowID($0.windowNumber) }
    }

    var isActive: Bool { phase != .idle }

    /// ⌥⇧8 toggle entry: selecting → cancel, capturing → stop, idle → begin.
    func toggle(backdropsProvider: @escaping () async -> [CGDirectDisplayID: CaptureResult]) {
        switch phase {
        case .idle:
            begin(backdropsProvider: backdropsProvider)
        case .selecting:
            areaSelection?.cancel()
        case .capturing:
            Task { await stop() }
        }
    }

    private func begin(backdropsProvider: @escaping () async -> [CGDirectDisplayID: CaptureResult]) {
        guard phase == .idle else { return }
        phase = .selecting
        let controller = AreaSelectionController()
        areaSelection = controller
        Task {
            let backdrops = await backdropsProvider()
            controller.begin(backdrops: backdrops) { [weak self] outcome in
                guard let self else { return }
                controller.teardown()
                self.areaSelection = nil
                guard case .selected(let selection) = outcome else {
                    self.phase = .idle
                    return
                }
                Task { await self.startCapture(selection: selection, backdrops: backdrops) }
            }
        }
    }

    private func startCapture(
        selection: AreaSelectionController.Selection,
        backdrops: [CGDirectDisplayID: CaptureResult]
    ) async {
        let scale = backdrops[selection.displayID]?.scale
            ?? NSScreen.main?.backingScaleFactor ?? 2

        // Chip first, so its window ID can be excluded from the feed.
        let chip = makeChipPanel(near: selection, displayID: selection.displayID)
        chipPanel = chip

        let source = SCStreamFrameSource(
            target: .region(displayID: selection.displayID, rect: selection.sourceRect),
            framesPerSecond: 8,
            excludedWindowIDs: [CGWindowID(chip.windowNumber)] + (stillExclusions?() ?? []),
            pixelFormat: kCVPixelFormatType_32BGRA,
            showsCursor: false
        )
        let session = ScrollCaptureSession(source: source, scale: scale)
        self.session = session
        do {
            try await session.start()
        } catch {
            log.error("scroll capture start failed: \(error)")
            teardownChip()
            self.session = nil
            phase = .idle
            return
        }
        phase = .capturing
        chip.contentView = FirstMouseHostingView(rootView: ScrollChipView(
            session: session,
            onStop: { [weak self] in Task { await self?.stop() } },
            onCancel: { [weak self] in Task { await self?.cancelCapture() } }
        ))
        chip.orderFrontRegardless()
    }

    func stop() async {
        guard phase == .capturing, let session else { return }
        teardownChip()
        do {
            let (result, stitch) = try await session.stop()
            log.info("""
            scroll capture: \(stitch.framesAppended) frames, \(stitch.joins) joins, \
            \(stitch.duplicates) duplicates, \(stitch.gaps) gaps, \
            \(stitch.ambiguousJoins) ambiguous, \(result.image.height)px tall
            """)
            if stitch.joins == 0 && stitch.gaps == 0 && stitch.ambiguousJoins == 0 {
                log.notice("scroll capture: no scrolling detected — single viewport delivered")
            }
            deliver?(result, stitch)
        } catch {
            log.error("scroll capture stop failed: \(error)")
        }
        self.session = nil
        phase = .idle
    }

    private func cancelCapture() async {
        guard phase == .capturing, let session else { return }
        teardownChip()
        await session.cancel()
        self.session = nil
        phase = .idle
        log.info("scroll capture cancelled")
    }

    // MARK: - Chip

    /// Docked just below the region (above it when the region touches the
    /// bottom edge), clamped on screen.
    private func makeChipPanel(
        near selection: AreaSelectionController.Selection, displayID: CGDirectDisplayID
    ) -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        let size = CGSize(width: 320, height: 44)
        let screen = NSScreen.screens.first { $0.displayID == displayID } ?? NSScreen.main!
        // Selection rect is display-local top-left; convert to global
        // bottom-left for window placement.
        let regionBottomY = screen.frame.maxY - (selection.sourceRect.maxY)
        let regionTopY = screen.frame.maxY - selection.sourceRect.minY
        let belowY = regionBottomY - size.height - 12
        let y = belowY >= screen.visibleFrame.minY ? belowY : min(
            regionTopY + 12, screen.visibleFrame.maxY - size.height
        )
        let x = min(
            max(screen.frame.minX + selection.sourceRect.midX - size.width / 2,
                screen.visibleFrame.minX + 8),
            screen.visibleFrame.maxX - size.width - 8
        )
        panel.setFrame(CGRect(x: x, y: y, width: size.width, height: size.height), display: false)
        return panel
    }

    private func teardownChip() {
        chipPanel?.close()
        chipPanel = nil
    }
}

/// The scroll control chip: pulsing record dot, live frame/row counts,
/// stop and cancel — the same glass capsule language as the rest of the
/// overlay chrome.
private struct ScrollChipView: View {
    var session: ScrollCaptureSession
    let onStop: () -> Void
    let onCancel: () -> Void

    @State private var pulsing = false

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.red)
                .frame(width: 9, height: 9)
                .opacity(pulsing ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true), value: pulsing)
                .onAppear { pulsing = true }

            VStack(alignment: .leading, spacing: 1) {
                Text("Scroll down slowly")
                    .font(.system(size: 12, weight: .semibold))
                Text("\(session.framesProcessed) frames · \(session.canvasRows) rows")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button(action: onStop) {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text("Stop")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor, in: Capsule())
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .help("Stop and stitch (⌥⇧8)")

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Cancel")
        }
        .padding(.horizontal, 12)
        .frame(width: 320, height: 44)
        .background(chipBackground)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 1))
    }

    @ViewBuilder
    private var chipBackground: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: .capsule)
        } else {
            Color.clear.background(.ultraThinMaterial)
        }
    }
}
