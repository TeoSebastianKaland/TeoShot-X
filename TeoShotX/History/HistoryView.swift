import AppKit
import SwiftUI
import TeoShotKit

/// Capture history browser: day-grouped thumbnail grid with the
/// All/Stills/Recordings filter, per-cell hover actions and drag-out, and
/// a click-to-preview overlay. The preview's STATE lives in the model
/// (browse-session state the window controller clears on close); the view
/// only renders it and routes dismissals.
struct HistoryView: View {
    @Bindable var model: HistoryBrowserModel
    let settings: SettingsStore

    private let columns = [GridItem(.adaptive(minimum: 168, maximum: 220), spacing: 12)]

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                filterBar
                Divider()
                if model.sections.isEmpty {
                    emptyState
                } else {
                    grid
                }
            }
            if let preview = model.preview {
                previewOverlay(preview)
                    .zIndex(1)
                    .transition(.opacity)
            }
        }
        .frame(minWidth: 520, minHeight: 400)
        .onAppear { model.refresh() }
    }

    // MARK: - Click-to-preview

    private func openPreview(for item: HistoryCellModel) {
        withAnimation(.easeOut(duration: 0.18)) { model.openPreview(for: item) }
    }

    private func closePreview() {
        withAnimation(.easeOut(duration: 0.15)) { model.closePreview() }
    }

    private func previewOverlay(_ content: HistoryPreview) -> some View {
        ZStack {
            // The pin scrim's dim-plus-material recipe; a click anywhere
            // that isn't chrome dismisses.
            Color.black.opacity(0.45)
                .background(.ultraThinMaterial)
                .onTapGesture { closePreview() }
            VStack(spacing: 12) {
                Image(nsImage: content.image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
                if content.isFallback {
                    Label("Original not available — showing thumbnail", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(HistoryGlass.capsule)
                }
            }
            .padding(28)
            .allowsHitTesting(false)
        }
        // The visible way out (Esc and backdrop click both work, but a
        // control must be discoverable — the red traffic light closes the
        // whole window, which is not what "back to the grid" means).
        .overlay(alignment: .topTrailing) {
            Button(action: closePreview) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(HistoryGlass.capsule)
            .padding(12)
            .help("Close preview")
            .accessibilityLabel("Close preview")
        }
        .background(EscapeCatcher { closePreview() })
    }

    private var filterBar: some View {
        Picker("Filter", selection: $model.filter) {
            ForEach(HistoryFilter.allCases) { filter in
                Text(filter.rawValue).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
        .frame(maxWidth: 320)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12, pinnedViews: [.sectionHeaders]) {
                ForEach(model.sections) { section in
                    Section {
                        ForEach(section.items) { item in
                            HistoryCell(
                                item: item,
                                model: model,
                                options: settings.saveOptions,
                                onPreview: { openPreview(for: item) }
                            )
                            .contextMenu { cellMenu(for: item) }
                        }
                    } header: {
                        Text(section.title)
                            .font(.headline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 6)
                            .background(.bar)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    /// Stills lead with Edit, enabled only while a master exists on disk
    /// (the saved file, or the history-owned full image). An evicted or
    /// legacy cell keeps a DISABLED Edit with "Original no longer
    /// available" — visible but not resurrectable, same honesty as the
    /// missing-file state. Saved cells keep Reveal/Open (disabled with an
    /// explanation when the file vanished); recordings are unchanged.
    /// Remove targets the RECORD; the wording must never read as file
    /// deletion.
    @ViewBuilder
    private func cellMenu(for item: HistoryCellModel) -> some View {
        if item.kind.isStill {
            Button("Edit", systemImage: "pencil.and.outline") {
                model.edit(item)
            }
            .disabled(!item.isEditable)
            if !item.isEditable, item.savedURL == nil {
                Text("Original no longer available")
            }
            if item.savedURL == nil {
                Divider()
            }
        }
        if item.savedURL != nil {
            Button("Reveal in Finder", systemImage: "magnifyingglass") {
                model.reveal(item)
            }
            .disabled(!item.fileExists)
            Button("Open", systemImage: "arrow.up.forward.app") {
                model.open(item)
            }
            .disabled(!item.fileExists)
            if !item.fileExists {
                Text("File no longer available")
            }
            Divider()
        }
        Button("Remove from History", systemImage: "trash", role: .destructive) {
            model.remove(id: item.id)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(emptyTitle, systemImage: "clock.arrow.circlepath")
        } description: {
            Text(emptyDescription)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: String {
        switch model.filter {
        case .all: "No Captures Yet"
        case .stills: "No Stills"
        case .recordings: "No Recordings"
        }
    }

    private var emptyDescription: String {
        switch model.filter {
        case .all: "Captures and recordings you take will appear here."
        case .stills: "Screenshots you take will appear here."
        case .recordings: "Screen recordings you take will appear here."
        }
    }
}

/// One capture: thumbnail (or kind glyph while none exists), kind + time,
/// duration badge on recordings. Hover fades in the action row; a click
/// on the thumbnail previews; a drag drags the master out as a file.
private struct HistoryCell: View {
    let item: HistoryCellModel
    let model: HistoryBrowserModel
    let options: SaveOptions
    let onPreview: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            thumbnail
            HStack(spacing: 4) {
                Image(systemName: item.kind.symbolName)
                    .foregroundStyle(.secondary)
                    .font(.caption)
                Text(item.kind.displayName)
                    .font(.callout.weight(.medium))
                Spacer(minLength: 0)
                Text(item.capturedAt.formatted(date: .omitted, time: .shortened))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 2)
        }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    private var thumbnail: some View {
        ZStack(alignment: .bottomTrailing) {
            // The cell sets the size and the image fills it as an overlay: a
            // .fill image reports its scaled width to layout, so a very wide
            // capture would stretch the cell across its neighbor.
            Color.clear
                .frame(height: 104)
                .frame(maxWidth: .infinity)
                .overlay {
                    if let image = item.thumbnail {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            // clipShape hides the overflow but still hit-tests it.
                            .allowsHitTesting(false)
                    } else {
                        Rectangle()
                            .fill(.quaternary.opacity(0.5))
                            .overlay {
                                Image(systemName: item.kind.symbolName)
                                    .font(.title2)
                                    .foregroundStyle(.tertiary)
                            }
                    }
                }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.separator, lineWidth: 1)
            }

            // Drag + click arbitration lives in the shared drag engine: a
            // real drag exports the master, a mere click previews.
            HistoryCellDragSource(
                item: item, model: model, options: options, onClick: onPreview
            )
            .frame(height: 104)

            if let duration = item.duration {
                Text(RecordingTimeFormat.minutesSeconds(duration))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        // An overlay never participates in layout: icons appearing cannot
        // reflow the grid. Top-trailing keeps clear of the duration badge.
        .overlay(alignment: .topTrailing) { hoverActions }
    }

    /// Hover-only action row: same functions as the context menu, same
    /// enabled-state honesty. Hidden from hit-testing while invisible so
    /// it can never swallow a drag or click.
    private var hoverActions: some View {
        HStack(spacing: 2) {
            hoverButton("Edit", systemImage: "pencil.and.outline", enabled: item.isEditable) {
                model.edit(item)
            }
            hoverButton("Copy", systemImage: "doc.on.doc", enabled: item.isEditable) {
                model.copy(item)
            }
            hoverButton(
                "Reveal in Finder", systemImage: "magnifyingglass",
                enabled: item.savedURL != nil && item.fileExists
            ) {
                model.reveal(item)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(HistoryGlass.capsule)
        .padding(6)
        .opacity(hovering ? 1 : 0)
        .allowsHitTesting(hovering)
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    private func hoverButton(
        _ label: String, systemImage: String, enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(label)
        .accessibilityLabel(label)
    }

    private var accessibilitySummary: String {
        var parts = [
            item.kind.displayName,
            item.capturedAt.formatted(date: .abbreviated, time: .shortened),
            "\(item.pixelWidth) by \(item.pixelHeight) pixels",
        ]
        if let duration = item.duration {
            parts.append("\(Int(duration.rounded())) seconds")
        }
        return parts.joined(separator: ", ")
    }
}

/// The app's Liquid Glass idiom (Toast/Countdown/Webcam pattern): real
/// glass on macOS 26, ultra-thin material below.
private enum HistoryGlass {
    @ViewBuilder
    static var capsule: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: .capsule)
        } else {
            Color.clear.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

/// Window-local Esc monitor for the preview's lifetime — the editor's
/// key-monitor pattern scoped to a view: installed when the overlay joins
/// a window, removed when it leaves, swallowing only Esc in this window.
private struct EscapeCatcher: NSViewRepresentable {
    let onEscape: () -> Void

    func makeNSView(context: Context) -> EscView {
        EscView(onEscape: onEscape)
    }

    func updateNSView(_ view: EscView, context: Context) {
        view.onEscape = onEscape
    }

    final class EscView: NSView {
        var onEscape: () -> Void
        private var monitor: Any?

        init(onEscape: @escaping () -> Void) {
            self.onEscape = onEscape
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self, event.window === self.window, event.keyCode == 53 else {
                        return event
                    }
                    self.onEscape()
                    return nil
                }
            } else if window == nil, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}

extension HistoryItemKind {
    var displayName: String {
        switch self {
        case .area: "Area"
        case .window: "Window"
        case .fullscreen: "Fullscreen"
        case .scrolling: "Scrolling"
        case .recording: "Recording"
        }
    }

    var symbolName: String {
        switch self {
        case .area: "rectangle.dashed"
        case .window: "macwindow"
        case .fullscreen: "display"
        case .scrolling: "arrow.up.and.down.square"
        case .recording: "record.circle"
        }
    }
}
