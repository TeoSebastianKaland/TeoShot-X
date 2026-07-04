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

    /// Set by the app delegate; opens the annotation editor.
    var annotateHandler: ((CaptureResult) -> Void)?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    func present(_ result: CaptureResult) {
        hidePanelTask?.cancel()
        hidePanelTask = nil
        items.append(QuickAccessItem(result: result))
        if items.count > Self.maxStack {
            items.removeFirst(items.count - Self.maxStack)
        }
        layoutPanel()
        panel?.orderFrontRegardless()
    }

    func save(_ item: QuickAccessItem) {
        let options = settings.saveOptions
        let result = item.result
        Task {
            do {
                let url = try await Task.detached {
                    try CaptureSaver().save(result, options: options)
                }.value
                log.info("quick access save: \(url.path)")
                remove(item)
            } catch {
                log.error("quick access save failed: \(error)")
            }
        }
    }

    func copy(_ item: QuickAccessItem) {
        CapturePasteboard.write(item.result)
        remove(item)
    }

    func dismiss(_ item: QuickAccessItem) {
        remove(item)
    }

    /// Routes the capture into the editor; like save/copy, the card's job
    /// is done and it leaves the stack.
    func annotate(_ item: QuickAccessItem) {
        annotateHandler?(item.result)
        remove(item)
    }

    func draggedOut(_ item: QuickAccessItem) {
        remove(item)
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
