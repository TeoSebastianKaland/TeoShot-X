import AppKit
import Foundation
import Observation
import TeoShotKit

/// The All / Stills / Recordings axis — a thin face over the store's
/// binary `stillsOnly` filter, not a new query dimension.
enum HistoryFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case stills = "Stills"
    case recordings = "Recordings"

    var id: String { rawValue }

    var stillsOnly: Bool? {
        switch self {
        case .all: nil
        case .stills: true
        case .recordings: false
        }
    }
}

/// Value snapshot of one history record. Views render these; SwiftData
/// objects never cross the store boundary into the UI.
struct HistoryCellModel: Identifiable {
    let id: UUID
    let kind: HistoryItemKind
    let capturedAt: Date
    let pixelWidth: Int
    let pixelHeight: Int
    let duration: TimeInterval?
    let thumbnail: NSImage?
    /// Where the capture was saved, if its disposition is `.saved`.
    let savedURL: URL?
    /// Whether `savedURL` pointed at a real file as of the last refresh.
    /// Actions re-check at click time — this drives the menu's enabled state.
    let fileExists: Bool
    /// The history-owned full-image master, if the record has one.
    let fullImageURL: URL?
    /// Whether `fullImageURL` pointed at a real file as of the last refresh.
    let fullImageExists: Bool

    /// Whether Edit is actionable as of the last refresh: a still with
    /// SOME master on disk — the user's saved file, or the history-owned
    /// full image. Never true from a thumbnail alone (evicted/legacy cells
    /// are reveal-only; the preview is not a master). `edit(_:)` re-checks
    /// at click time.
    var isEditable: Bool {
        kind.isStill && ((savedURL != nil && fileExists) || (fullImageURL != nil && fullImageExists))
    }
}

/// One day's captures, newest day first, items newest first within.
struct HistoryDaySection: Identifiable {
    let day: Date
    let items: [HistoryCellModel]

    var id: Date { day }

    var title: String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

/// What the click-to-preview overlay shows: the reconstructed master when
/// one exists, else the thumbnail WITH the fallback flag — a blurry
/// stand-in must never masquerade as the original.
struct HistoryPreview {
    let image: NSImage
    let isFallback: Bool
}

/// Read-only browse state: fetches through CaptureHistoryStore, maps to
/// value models, groups by day. A nil store (container failed to open)
/// degrades to a permanent empty state — browsing must never crash the app.
@MainActor
@Observable
final class HistoryBrowserModel {
    var filter: HistoryFilter = .all {
        didSet { refresh() }
    }
    private(set) var sections: [HistoryDaySection] = []

    /// Edit-from-history: receives the reconstructed CaptureResult; the
    /// app layer opens the (one and only) editor with it. Mirrors
    /// quickAccess.annotateHandler.
    @ObservationIgnored var editHandler: ((CaptureResult) -> Void)?

    /// The open click-to-preview overlay, if any. Browse-SESSION state,
    /// owned here (not view @State) so the window controller can clear it
    /// when the session ends — a reopened History window must always land
    /// on the grid, never a resurrected stale overlay.
    private(set) var preview: HistoryPreview?

    private let store: CaptureHistoryStore?

    init(store: CaptureHistoryStore?) {
        self.store = store
    }

    func refresh() {
        guard let store else {
            sections = []
            return
        }
        let cells = store.records(stillsOnly: filter.stillsOnly).map { record in
            let savedURL: URL? = if case .saved(let url) = record.disposition { url } else { nil }
            let fullImageURL: URL? = record.fullImageBytes != nil
                ? store.fullImageURL(for: record.recordID) : nil
            return HistoryCellModel(
                id: record.recordID,
                kind: record.kind,
                capturedAt: record.capturedAt,
                pixelWidth: record.pixelWidth,
                pixelHeight: record.pixelHeight,
                duration: record.duration,
                thumbnail: record.thumbnail.flatMap(NSImage.init(data:)),
                savedURL: savedURL,
                fileExists: savedURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false,
                fullImageURL: fullImageURL,
                fullImageExists: fullImageURL
                    .map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            )
        }
        // Store order is newest-first; grouping must keep it in both axes.
        let calendar = Calendar.current
        var order: [Date] = []
        var byDay: [Date: [HistoryCellModel]] = [:]
        for cell in cells {
            let day = calendar.startOfDay(for: cell.capturedAt)
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(cell)
        }
        sections = order.map { HistoryDaySection(day: $0, items: byDay[$0]!) }
    }

    // MARK: - Cell actions (S4b)

    /// Removes the RECORD (and its thumbnail, via the store) — never the
    /// user's saved file. The store API is the only deletion path.
    func remove(id: UUID) {
        store?.delete(id: id)
        refresh()
    }

    func reveal(_ item: HistoryCellModel) {
        guard let url = extantFileURL(of: item) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func open(_ item: HistoryCellModel) {
        guard let url = extantFileURL(of: item) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Click-time re-guard: the file can vanish between refresh and click.
    /// A miss refreshes so the stale cell flips to its unavailable state
    /// instead of continuing to look actionable.
    private func extantFileURL(of item: HistoryCellModel) -> URL? {
        guard let url = item.savedURL, FileManager.default.fileExists(atPath: url.path) else {
            refresh()
            return nil
        }
        return url
    }

    // MARK: - Edit (editable history)

    /// Opens the cell's master in the annotation editor. Same click-time
    /// re-guard as the file actions: masters can vanish between refresh
    /// and click (file deleted, budget eviction) — a miss refreshes,
    /// never fabricates.
    func edit(_ item: HistoryCellModel) {
        guard let result = reconstruct(item) else {
            refresh()
            return
        }
        editHandler?(result)
    }

    /// Copies the cell's master to the pasteboard — full pixels, exactly
    /// like the card's Copy. Never falls back to the thumbnail: a copy
    /// must be the capture, not a 320px preview of it.
    func copy(_ item: HistoryCellModel) {
        guard let result = reconstruct(item) else {
            refresh()
            return
        }
        CapturePasteboard.write(result)
    }

    /// Rebuilds a CaptureResult from the cell's master: the user's saved
    /// file when extant (it is the master — including its scaling), else
    /// the history-owned full image; scale from the file's embedded DPI.
    /// Nil when no master exists — callers degrade honestly, never to the
    /// thumbnail.
    func reconstruct(_ item: HistoryCellModel) -> CaptureResult? {
        guard let url = editableMasterURL(of: item),
              let kind = item.kind.captureKind,
              let loaded = CapturedImageLoader.load(from: url) else {
            return nil
        }
        return CaptureResult(
            image: loaded.image,
            scale: loaded.scale,
            capturedAt: item.capturedAt,
            kind: kind
        )
    }

    private func editableMasterURL(of item: HistoryCellModel) -> URL? {
        if let url = item.savedURL, FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        if let url = item.fullImageURL, FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    // MARK: - Click-to-preview

    /// Full pixels when a master exists; the thumbnail plus the honest
    /// fallback flag when it doesn't (evicted/legacy). A record with
    /// neither opens nothing — there is nothing truthful to enlarge.
    func openPreview(for item: HistoryCellModel) {
        if let result = reconstruct(item) {
            preview = HistoryPreview(
                image: NSImage(cgImage: result.image, size: result.pointSize),
                isFallback: false
            )
        } else if let thumbnail = item.thumbnail {
            preview = HistoryPreview(image: thumbnail, isFallback: true)
        }
    }

    func closePreview() {
        preview = nil
    }
}
