import SwiftUI
import TeoShotKit

/// History housekeeping: retention, the full-image disk budget, and an
/// honest readout of what HistoryImages/ actually occupies. Changes act
/// immediately — each onChange re-syncs the live store and re-runs the
/// prune, mirroring the launch-time sync in AppDelegate.
struct HistorySettingsTab: View {
    @Bindable var settings: SettingsStore
    var historyStore: CaptureHistoryStore?

    @State private var diskUsageBytes: Int?

    /// Deliberately tops out at 1 GB — a budget control shouldn't invite
    /// filling the disk. A hand-edited value off this list shows as its
    /// own option rather than silently snapping to a preset.
    private static let budgetPresets: [(bytes: Int, label: String)] = [
        (100 << 20, "100 MB"),
        (250 << 20, "250 MB"),
        (500 << 20, "500 MB"),
        (1 << 30, "1 GB"),
    ]

    var body: some View {
        Form {
            Section("Capture History") {
                Picker("Keep entries for", selection: $settings.historyRetention) {
                    Text("Off — no history").tag(HistoryRetention.off)
                    Text("1 day").tag(HistoryRetention.oneDay)
                    Text("1 week").tag(HistoryRetention.oneWeek)
                    Text("1 month").tag(HistoryRetention.oneMonth)
                }
                Text("Expired entries are removed with their thumbnails and editable originals. Files you saved are never touched.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Editable Originals") {
                Picker("Disk budget", selection: $settings.historyImageBudgetBytes) {
                    ForEach(budgetOptions, id: \.bytes) { option in
                        Text(option.label).tag(option.bytes)
                    }
                }
                LabeledContent("In use") {
                    Text(diskUsageBytes.map(Self.byteLabel) ?? "—")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Text("Past the budget, the oldest originals are removed; their history entries and thumbnails stay, and those captures can no longer be re-edited.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.historyRetention) { _, retention in
            historyStore?.retention = retention
            pruneAndRefresh()
        }
        .onChange(of: settings.historyImageBudgetBytes) { _, budget in
            historyStore?.fullImageBudgetBytes = budget
            pruneAndRefresh()
        }
        .task {
            refreshUsage()
            guard let historyStore else { return }
            // Live readout: any ledger change (insert, eviction, delete)
            // re-measures. Structured, so it dies with the view.
            for await _ in NotificationCenter.default.notifications(
                named: CaptureHistoryStore.didChangeNotification, object: historyStore
            ) {
                refreshUsage()
            }
        }
    }

    private var budgetOptions: [(bytes: Int, label: String)] {
        let current = settings.historyImageBudgetBytes
        guard !Self.budgetPresets.contains(where: { $0.bytes == current }) else {
            return Self.budgetPresets
        }
        return (Self.budgetPresets + [(current, Self.byteLabel(current))])
            .sorted { $0.bytes < $1.bytes }
    }

    /// The store reads both values at prune time, so the sync above is the
    /// whole re-wire; the prune makes a shrink act now instead of at the
    /// next insert. Its didChange post (only if something changed) also
    /// refreshes the readout — the explicit call covers the no-op case
    /// so the label never goes stale after a directory-level surprise.
    private func pruneAndRefresh() {
        historyStore?.pruneExpired()
        refreshUsage()
    }

    /// Measurement is directory I/O — off the main actor, result applied
    /// back on it.
    private func refreshUsage() {
        guard let historyStore else { return }
        Task {
            let bytes = await Task.detached(priority: .utility) {
                historyStore.measureFullImageDiskUsageBytes()
            }.value
            diskUsageBytes = bytes
        }
    }

    /// Binary units to match the preset math (500 MB = 500 « 20 bytes).
    private static func byteLabel(_ bytes: Int) -> String {
        bytes.formatted(.byteCount(style: .memory))
    }
}
