import AppKit
import OSLog
import SwiftUI
import TeoShotKit

/// The single post-capture route: every CaptureResult lands here as a card
/// in the corner stack, and leaves by save, copy, drag-out, or dismissal.
@Observable @MainActor
final class QuickAccessOverlayController {
    private(set) var items: [QuickAccessItem] = []

    /// Oldest cards fall off past this; a taller stack stops being "quick".
    static let maxStack = 5

    static let cardSize = CGSize(width: 240, height: 171)
    static let cardSpacing: CGFloat = 10
    /// Room around the cards so their shadows aren't clipped by the panel.
    static let contentPadding: CGFloat = 30
    private static let cornerMargin: CGFloat = 12

    private var panel: QuickAccessPanel?
    private var hidePanelTask: Task<Void, Never>?
    private let settings: SettingsStore
    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "quickaccess")

    /// Set by the app delegate; opens the annotation editor. Carries the
    /// history record ID because the editor resolves the record LATER
    /// (round-trip hand-back, like the trim window).
    var annotateHandler: ((CaptureResult, UUID?) -> Void)?

    /// Set by the app delegate; opens the trim window for a recording.
    /// Carries the history record ID because the trim window resolves the
    /// record LATER (its save happens outside the stack).
    var trimHandler: ((RecordingResult, UUID?) -> Void)?

    /// Set by the app delegate; floats the capture as a pinned window.
    var pinHandler: ((CaptureResult) -> Void)?

    /// Set by the app delegate; resolves the card's history record as the
    /// card leaves the stack. Nil-safe: history being unavailable never
    /// changes card behavior.
    var dispositionHandler: ((UUID, CaptureDisposition) -> Void)?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    /// The window stills must exclude; nil while no cards are showing.
    /// Checked for visibility because the panel outlives an emptied stack,
    /// and an ordered-out window's number isn't guaranteed to be valid.
    var windowID: CGWindowID? {
        guard let panel, panel.isVisible else { return nil }
        return CGWindowID(panel.windowNumber)
    }

    func present(_ result: CaptureResult, historyRecordID: UUID? = nil) {
        present(QuickAccessItem(result: result, historyRecordID: historyRecordID))
    }

    func present(
        _ recording: RecordingResult,
        poster: VideoThumbnailer.Poster?,
        historyRecordID: UUID? = nil
    ) {
        present(QuickAccessItem(recording: recording, poster: poster, historyRecordID: historyRecordID))
    }

    private func present(_ item: QuickAccessItem) {
        hidePanelTask?.cancel()
        hidePanelTask = nil
        // Overflow evicts retakeable screenshots only; video cards stay
        // until the user routes them (their temp file is real work).
        let evictable = items.map { $0.recordingResult == nil }
        for index in QuickAccessEviction.indicesToEvict(
            evictable: evictable, cap: Self.maxStack
        ).reversed() {
            items.remove(at: index)
        }
        items.append(item)
        layoutPanel()
        panel?.orderFrontRegardless()
    }

    func save(_ item: QuickAccessItem) {
        let options = settings.saveOptions
        Task {
            do {
                let url: URL
                switch item.payload {
                case .image(let result):
                    url = try await Task.detached {
                        try CaptureSaver().save(result, options: options)
                    }.value
                    log.info("quick access save: \(url.path)")
                case .video(let result):
                    url = try await Task.detached {
                        try RecordingSaver().save(result, options: options)
                    }.value
                    log.info("quick access recording save: \(url.path)")
                }
                resolve(item, as: .saved(url))
                remove(item)
            } catch {
                log.error("quick access save failed: \(error)")
            }
        }
    }

    func copy(_ item: QuickAccessItem) {
        guard let result = item.imageResult else { return }
        CapturePasteboard.write(result)
        resolve(item, as: .copied)
        remove(item)
    }

    func dismiss(_ item: QuickAccessItem) {
        deleteTempFile(of: item)
        resolve(item, as: .dismissed)
        remove(item)
    }

    /// Hands the capture to the editor, which owns it while open and hands
    /// a card back (baked on Done, original on cancel) with the SAME record
    /// — like the trim window. The record stays PENDING here: annotating is
    /// not an outcome, so the honest disposition waits for the returned
    /// card's real exit (save/copy/drag/dismiss). Mirrors `trim(_:)`.
    func annotate(_ item: QuickAccessItem) {
        guard let result = item.imageResult else { return }
        annotateHandler?(result, item.historyRecordID)
        remove(item)
    }

    /// Hands the recording to the trim window, which owns the temp file
    /// until it saves, exports, or hands the card back. The record stays
    /// PENDING here — trim-save resolves it, hand-back re-presents it with
    /// the same record ID (no double-record).
    func trim(_ item: QuickAccessItem) {
        guard let result = item.recordingResult else { return }
        trimHandler?(result, item.historyRecordID)
        remove(item)
    }

    /// Floats the capture as a pin; the card's job is done.
    func pin(_ item: QuickAccessItem) {
        guard let result = item.imageResult else { return }
        pinHandler?(result)
        resolve(item, as: .pinned)
        remove(item)
    }

    /// A dismissed recording is abandoned: its temp file goes with it.
    /// Save and drag-out MOVE the temp file instead, so this only fires
    /// for cards that still own one.
    private func deleteTempFile(of item: QuickAccessItem) {
        guard let recording = item.recordingResult else { return }
        try? FileManager.default.removeItem(at: recording.url)
    }

    /// Drag-out's destination is unknowable here, so the record stays
    /// PENDING — the honest state (owner ruling, S4c).
    func draggedOut(_ item: QuickAccessItem) {
        remove(item)
    }

    /// Card → history resolution. Nil record ID (store unavailable at
    /// delivery) resolves nothing; card behavior is identical either way.
    private func resolve(_ item: QuickAccessItem, as disposition: CaptureDisposition) {
        guard let recordID = item.historyRecordID else { return }
        dispositionHandler?(recordID, disposition)
    }

    var saveOptions: SaveOptions { settings.saveOptions }

    private func remove(_ item: QuickAccessItem) {
        items.removeAll { $0.id == item.id }
        // Let the removal animation play before the panel shrinks or hides.
        hidePanelTask?.cancel()
        hidePanelTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            if self.items.isEmpty {
                self.panel?.orderOut(nil)
                // Stack emptied: reap any aged-out drag-out temp slots (the
                // in-flight one, younger than the gate, is left alone).
                DragOutTempStore.sweep()
            } else {
                self.layoutPanel()
            }
        }
    }

    private func layoutPanel() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let panel = ensurePanel()
        let count = max(items.count, 1)
        let contentHeight = CGFloat(count) * Self.cardSize.height
            + CGFloat(count - 1) * Self.cardSpacing
        let size = CGSize(
            width: Self.cardSize.width + Self.contentPadding * 2,
            height: contentHeight + Self.contentPadding * 2
        )
        let visible = screen.visibleFrame
        let origin = CGPoint(
            x: visible.minX + Self.cornerMargin - Self.contentPadding,
            y: visible.minY + Self.cornerMargin - Self.contentPadding
        )
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    private func ensurePanel() -> QuickAccessPanel {
        if let panel { return panel }
        let newPanel = QuickAccessPanel()
        newPanel.contentView = FirstMouseHostingView(rootView: QuickAccessStackView(controller: self))
        panel = newPanel
        return newPanel
    }
}
