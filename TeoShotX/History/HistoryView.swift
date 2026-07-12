import SwiftUI
import TeoShotKit

/// Read-only capture history browser: day-grouped thumbnail grid with the
/// All/Stills/Recordings filter. Deliberately inert this slice — cells are
/// not buttons yet; reveal/reopen/delete arrive in S4b.
struct HistoryView: View {
    @Bindable var model: HistoryBrowserModel

    private let columns = [GridItem(.adaptive(minimum: 168, maximum: 220), spacing: 12)]

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Divider()
            if model.sections.isEmpty {
                emptyState
            } else {
                grid
            }
        }
        .frame(minWidth: 520, minHeight: 400)
        .onAppear { model.refresh() }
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
                            HistoryCell(item: item)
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
/// duration badge on recordings.
private struct HistoryCell: View {
    let item: HistoryCellModel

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
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    private var thumbnail: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image = item.thumbnail {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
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
            .frame(height: 104)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.separator, lineWidth: 1)
            }

            if let duration = item.duration {
                Text(RecordingTimeFormat.minutesSeconds(duration))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(6)
            }
        }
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
