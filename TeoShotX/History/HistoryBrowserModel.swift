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
            HistoryCellModel(
                id: record.recordID,
                kind: record.kind,
                capturedAt: record.capturedAt,
                pixelWidth: record.pixelWidth,
                pixelHeight: record.pixelHeight,
                duration: record.duration,
                thumbnail: record.thumbnail.flatMap(NSImage.init(data:))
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
}
