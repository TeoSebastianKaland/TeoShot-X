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
        let view = DragSourceView(
            dragImage: item.thumbnail,
            onDraggedOut: onDraggedOut,
            onClick: nil
        )
        view.makeDragFile = makeDragFile(options: options)
        return view
    }

    func updateNSView(_ view: DragSourceView, context: Context) {
        view.makeDragFile = makeDragFile(options: options)
    }

    /// Stills get a temp file written at drag-start (bytes are in memory);
    /// recordings get a hardlink to their already-encoded temp .mp4. Both
    /// live in DragOutTempStore, which reaps them.
    private func makeDragFile(options: SaveOptions) -> @MainActor () throws -> URL {
        let item = item
        return {
            switch item.payload {
            case .image(let result):
                return try DragOutTempStore.prepareStill(result, options: options)
            case .video(let recording):
                return DragOutTempStore.prepareRecording(recording, options: options)
            }
        }
    }
}

/// The one drag-out engine, shared by the Quick Access card and history
/// cells: a payload closure produces the real file at drag-start, and an
/// optional click handler fires on a press that never became a drag —
/// crossing the drag threshold cancels the click, so a drag can never
/// also open a preview.
final class DragSourceView: NSView, NSDraggingSource {
    /// Produces the file to put on the pasteboard at drag-start. Throwing
    /// aborts the drag. Main-actor: it runs inside the mouse event.
    var makeDragFile: @MainActor () throws -> URL = { throw CocoaError(.fileNoSuchFile) }
    var dragImage: NSImage
    private let onDraggedOut: () -> Void
    /// Completed press with no drag — the click path (history preview).
    /// Nil for the Quick Access card, whose clicks do nothing.
    private let onClick: (() -> Void)?
    private var mouseDownEvent: NSEvent?
    /// The temp file handed to the current drag; reaped when the drag ends.
    private var draggedFileURL: URL?

    init(dragImage: NSImage, onDraggedOut: @escaping () -> Void, onClick: (() -> Void)?) {
        self.dragImage = dragImage
        self.onDraggedOut = onDraggedOut
        self.onClick = onClick
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
    }

    override func mouseUp(with event: NSEvent) {
        // A press that never crossed the drag threshold is a click.
        if mouseDownEvent != nil {
            mouseDownEvent = nil
            onClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let downEvent = mouseDownEvent else { return }
        let start = downEvent.locationInWindow
        let now = event.locationInWindow
        guard hypot(now.x - start.x, now.y - start.y) > 4 else { return }
        mouseDownEvent = nil

        // Put a REAL file on the pasteboard at drag-start (not a promise),
        // so any file-accepting destination lands the drop.
        let fileURL: URL
        do {
            fileURL = try makeDragFile()
        } catch {
            dragLog.error("drag-out payload prep failed, drag aborted: \(error)")
            return
        }
        draggedFileURL = fileURL
        dragLog.info("starting drag session with file \(fileURL.lastPathComponent)")

        let dragItem = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        dragItem.setDraggingFrame(bounds, contents: dragImage)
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
        // still wrote one). Best-effort; the age-gated sweep is the
        // guarantee. No-op for files outside the temp store — a history
        // cell dragging the user's own saved file must never reap it.
        if let url = draggedFileURL {
            DragOutTempStore.scheduleReap(url)
            draggedFileURL = nil
        }
        if operation.contains(.copy) {
            onDraggedOut()
        }
    }
}

/// History-cell face of the drag engine: saved cells drag the user's real
/// file directly (the drop copies it); master-only cells encode a temp
/// file from the reconstruction, exactly like a card drag. A click that
/// never becomes a drag opens the preview.
struct HistoryCellDragSource: NSViewRepresentable {
    let item: HistoryCellModel
    let model: HistoryBrowserModel
    let options: SaveOptions
    let onClick: () -> Void

    func makeNSView(context: Context) -> DragSourceView {
        let view = DragSourceView(
            dragImage: item.thumbnail ?? NSImage(size: .zero),
            onDraggedOut: {},
            onClick: onClick
        )
        view.makeDragFile = makeDragFile()
        return view
    }

    func updateNSView(_ view: DragSourceView, context: Context) {
        view.makeDragFile = makeDragFile()
        view.dragImage = item.thumbnail ?? NSImage(size: .zero)
    }

    private func makeDragFile() -> @MainActor () throws -> URL {
        let item = item
        let model = model
        let options = options
        return {
            // The user's saved file is the master — drag it as-is.
            if let url = item.savedURL, FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            // Otherwise the history-owned master, encoded per the user's
            // save settings into a reaped temp slot (the card-drag path).
            guard let result = model.reconstruct(item) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return try DragOutTempStore.prepareStill(result, options: options)
        }
    }
}
