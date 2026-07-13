import AppKit
import AVKit
import OSLog
import SwiftUI
import TeoShotKit

/// Trim + GIF export for one recording, reached from the video card. The
/// window owns the temp movie while open; it either consumes it (save
/// trimmed video) or hands it back to the Quick Access stack (cancel, or
/// after a GIF export — the mp4 is still the user's to route).
@MainActor
final class TrimWindowController: NSObject, NSWindowDelegate {
    let id = UUID()
    /// `handBack` is true when the recording still exists and should
    /// return to the stack.
    var onClose: ((UUID, _ handBack: Bool) -> Void)?
    /// Fires when the (possibly trimmed) video lands on disk — the
    /// deferred `.saved` resolution for the card's history record.
    var onSavedToDisk: ((URL) -> Void)?

    private let recording: RecordingResult
    private let settings: SettingsStore
    private let window: NSWindow
    private let model: TrimModel
    private var closingHandled = false
    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "trim")

    init(recording: RecordingResult, settings: SettingsStore) {
        self.recording = recording
        self.settings = settings
        model = TrimModel(recording: recording)

        window = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Trim Recording"
        window.isReleasedWhenClosed = false

        super.init()

        window.contentView = NSHostingView(rootView: TrimView(
            model: model,
            onCancel: { [weak self] in self?.finish(handBack: true) },
            onSaveVideo: { [weak self] in self?.saveVideo() },
            onExportGIF: { [weak self] in self?.exportGIF() }
        ))
        window.setContentSize(NSSize(width: 620, height: 500))
        window.center()
        window.delegate = self
    }

    func show() {
        NSRunningApplication.current.activate(options: [.activateIgnoringOtherApps])
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Title-bar close = cancel: the recording goes back to the stack.
        if !closingHandled {
            closingHandled = true
            model.player.pause()
            onClose?(id, true)
        }
    }

    private func finish(handBack: Bool) {
        guard !closingHandled else { return }
        closingHandled = true
        model.player.pause()
        onClose?(id, handBack)
        window.close()
    }

    private func saveVideo() {
        let selection = model.selection
        let options = settings.saveOptions
        let recording = recording
        model.busy = "Saving video…"
        Task {
            do {
                let url: URL
                if selection.isFullRange(duration: recording.duration) {
                    // Nothing trimmed: the save is just the usual move.
                    url = try RecordingSaver().save(recording, options: options)
                } else {
                    let trimmed = try await VideoTrimmer.trim(
                        movieAt: recording.url, to: selection.range
                    )
                    url = try RecordingSaver().save(
                        movieAt: trimmed, startedAt: recording.startedAt, options: options
                    )
                    try? FileManager.default.removeItem(at: recording.url)
                }
                log.info("trimmed video saved: \(url.lastPathComponent) (\(selection.length, format: .fixed(precision: 1))s)")
                onSavedToDisk?(url)
                finish(handBack: false)
            } catch {
                log.error("trim save failed: \(error)")
                model.busy = nil
            }
        }
    }

    private func exportGIF() {
        let selection = model.selection
        let options = settings.saveOptions
        let recording = recording
        model.busy = "Exporting GIF…"
        Task {
            do {
                try FileManager.default.createDirectory(
                    at: options.directory, withIntermediateDirectories: true
                )
                let base = FilenameTemplateRenderer.render(options.template, date: recording.startedAt)
                let destination = SaveNaming.collisionFreeURL(
                    in: options.directory, base: base, fileExtension: "gif"
                )
                let range = selection.isFullRange(duration: recording.duration)
                    ? nil : selection.range
                let summary = try await GIFExporter.export(
                    movieAt: recording.url, timeRange: range,
                    settings: GIFExportSettings(
                        framesPerSecond: settings.gifFramesPerSecond,
                        maxWidth: CGFloat(settings.gifMaxWidthPixels)
                    ),
                    to: destination
                )
                let megabytes = Double(summary.byteCount) / 1_048_576
                log.info("""
                gif export: \(destination.lastPathComponent), \
                \(summary.frameCount) frames, \
                \(Int(summary.pixelSize.width))×\(Int(summary.pixelSize.height)) px, \
                \(megabytes, format: .fixed(precision: 2)) MB
                """)
                // The mp4 still exists — hand the card back.
                finish(handBack: true)
            } catch {
                log.error("gif export failed: \(error)")
                model.busy = nil
            }
        }
    }
}

/// View-facing state: the selection, the shared player, the filmstrip.
@Observable @MainActor
final class TrimModel {
    let duration: TimeInterval
    let player: AVPlayer
    var selection: TrimSelection
    var filmstrip: [CGImage] = []
    /// Non-nil while an export runs; the label shown over the disabled UI.
    var busy: String?

    init(recording: RecordingResult) {
        duration = recording.duration
        player = VideoPreview.player(for: recording.url)
        selection = .fullRange(duration: recording.duration)
        Task {
            filmstrip = await VideoPreview.filmstrip(movieAt: recording.url, count: 10)
        }
    }

    func seek(to time: TimeInterval) {
        player.seek(
            to: CMTime(seconds: time, preferredTimescale: 600),
            toleranceBefore: .zero, toleranceAfter: .zero
        )
    }
}

private struct TrimView: View {
    @Bindable var model: TrimModel
    let onCancel: () -> Void
    let onSaveVideo: () -> Void
    let onExportGIF: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            VideoPlayer(player: model.player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            TrimStrip(model: model)
                .frame(height: 52)

            HStack {
                Text(rangeLabel)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Export GIF…", action: onExportGIF)
                Button("Save Video", action: onSaveVideo)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(minWidth: 620, minHeight: 480)
        .disabled(model.busy != nil)
        .overlay {
            if let busy = model.busy {
                ZStack {
                    Rectangle().fill(.regularMaterial).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(busy).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var rangeLabel: String {
        "\(timecode(model.selection.start)) – \(timecode(model.selection.end))"
            + "  ·  \(String(format: "%.1f", model.selection.length))s selected"
    }

    private func timecode(_ t: TimeInterval) -> String {
        let total = Int(t)
        return String(format: "%d:%02d.%d", total / 60, total % 60,
                      Int((t - t.rounded(.down)) * 10))
    }
}

/// Filmstrip track with two trim handles. Regions outside the selection
/// are dimmed; drags clamp through TrimSelection so the minimum length and
/// asset bounds hold, and scrub the player to the moving edge.
private struct TrimStrip: View {
    @Bindable var model: TrimModel

    private let handleWidth: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                filmstrip(width: width)
                dimming(width: width)
                selectionFrame(width: width)
            }
            // Handle drags read absolute strip positions, not handle-local.
            .coordinateSpace(name: "trimstrip")
        }
    }

    private func x(for time: TimeInterval, width: CGFloat) -> CGFloat {
        guard model.duration > 0 else { return 0 }
        return CGFloat(time / model.duration) * width
    }

    private func time(for x: CGFloat, width: CGFloat) -> TimeInterval {
        guard width > 0 else { return 0 }
        return TimeInterval(min(max(x, 0), width) / width) * model.duration
    }

    private func filmstrip(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            if model.filmstrip.isEmpty {
                Rectangle().fill(Color.black.opacity(0.85))
            } else {
                ForEach(Array(model.filmstrip.enumerated()), id: \.offset) { _, frame in
                    Image(decorative: frame, scale: 2)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: width / CGFloat(model.filmstrip.count))
                        .clipped()
                }
            }
        }
        .frame(width: width)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func dimming(width: CGFloat) -> some View {
        let startX = x(for: model.selection.start, width: width)
        let endX = x(for: model.selection.end, width: width)
        return HStack(spacing: 0) {
            Rectangle().fill(Color.black.opacity(0.55)).frame(width: startX)
            Color.clear.frame(width: max(0, endX - startX))
            Rectangle().fill(Color.black.opacity(0.55))
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .allowsHitTesting(false)
    }

    private func selectionFrame(width: CGFloat) -> some View {
        let startX = x(for: model.selection.start, width: width)
        let endX = x(for: model.selection.end, width: width)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .frame(width: max(handleWidth * 2, endX - startX))
                .offset(x: startX)
                .allowsHitTesting(false)
            handle(atX: startX, movingStart: true, width: width)
            handle(atX: endX - handleWidth, movingStart: false, width: width)
        }
    }

    private func handle(atX x: CGFloat, movingStart: Bool, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(Color.accentColor)
            .overlay(
                Capsule()
                    .fill(.white.opacity(0.9))
                    .frame(width: 2, height: 18)
            )
            .frame(width: handleWidth)
            .offset(x: x)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("trimstrip"))
                    .onChanged { value in
                        let t = time(for: value.location.x, width: width)
                        var selection = model.selection
                        if movingStart { selection.start = t } else { selection.end = t }
                        model.selection = selection.clamped(
                            duration: model.duration, movingStart: movingStart
                        )
                        model.seek(to: movingStart ? model.selection.start : model.selection.end)
                    }
            )
    }
}

