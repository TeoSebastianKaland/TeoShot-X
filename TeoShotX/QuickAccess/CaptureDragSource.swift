import AppKit
import OSLog
import SwiftUI
import TeoShotKit

private let dragLog = Logger(subsystem: "com.teokaland.TeoShotX", category: "drag")

/// Transparent AppKit layer over a card's thumbnail that turns a drag into
/// a REAL file on the pasteboard (via DragOutTempStore) at drag-start, so
/// any file-accepting destination — Finder, browsers, terminals — lands the
/// drop.
struct CaptureDragSource: NSViewRepresentable {
    let item: QuickAccessItem
    let options: SaveOptions
    let onDraggedOut: () -> Void

    func makeNSView(context: Context) -> DragSourceView {
        DragSourceView(item: item, options: options, onDraggedOut: onDraggedOut)
    }

    func updateNSView(_ view: DragSourceView, context: Context) {
        view.options = options
    }
}

final class DragSourceView: NSView, NSDraggingSource {
    var options: SaveOptions
    private let item: QuickAccessItem
    private let onDraggedOut: () -> Void
    private var mouseDownEvent: NSEvent?
    /// The temp file handed to the current drag; reaped when the drag ends.
    private var draggedFileURL: URL?

    init(item: QuickAccessItem, options: SaveOptions, onDraggedOut: @escaping () -> Void) {
        self.item = item
        self.options = options
        self.onDraggedOut = onDraggedOut
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let downEvent = mouseDownEvent else { return }
        let start = downEvent.locationInWindow
        let now = event.locationInWindow
        guard hypot(now.x - start.x, now.y - start.y) > 4 else { return }
        mouseDownEvent = nil

        // Put a REAL file on the pasteboard at drag-start (not a promise), so
        // any file-accepting destination lands the drop. Stills get a temp
        // file written now (bytes are in memory); recordings get a hardlink to
        // their already-encoded temp .mp4. Both live in DragOutTempStore, which
        // reaps them.
        let fileURL: URL
        switch item.payload {
        case .image(let result):
            do {
                fileURL = try DragOutTempStore.prepareStill(result, options: options)
            } catch {
                dragLog.error("drag-out still prep failed, drag aborted: \(error)")
                return
            }
        case .video(let recording):
            fileURL = DragOutTempStore.prepareRecording(recording, options: options)
        }
        draggedFileURL = fileURL
        dragLog.info("starting drag session with file \(fileURL.lastPathComponent)")

        let dragItem = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        dragItem.setDraggingFrame(bounds, contents: item.thumbnail)
        beginDraggingSession(with: [dragItem], event: downEvent, source: self)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(
        _ session: NSDraggingSession, endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        dragLog.info("drag session ended, operation rawValue \(operation.rawValue)")
        // Reap the drag's temp file regardless of outcome (a cancelled drag
        // still wrote one). Best-effort; the age-gated sweep is the guarantee.
        if let url = draggedFileURL {
            DragOutTempStore.scheduleReap(url)
            draggedFileURL = nil
        }
        if operation.contains(.copy) {
            onDraggedOut()
        }
    }
}
