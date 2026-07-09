import AppKit
import OSLog
import SwiftUI
import TeoShotKit
import UniformTypeIdentifiers

private let dragLog = Logger(subsystem: "com.teokaland.TeoShotX", category: "drag")

/// Transparent AppKit layer over a card's thumbnail that turns a drag into
/// a REAL file on the pasteboard (via DragOutTempStore) at drag-start, so
/// any file-accepting destination — Finder, browsers, terminals — lands the
/// drop. (The file-promise delegates below are the prior, promise-only path,
/// kept unused as a fallback while the real-URL path proves out.)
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

/// Redeems the file promise. Immutable value state so the writer can run
/// on the promise queue while the UI stays untouched.
final class CapturePromiseDelegate: NSObject, NSFilePromiseProviderDelegate {
    private let result: CaptureResult
    private let options: SaveOptions
    private let queue = OperationQueue()

    init(result: CaptureResult, options: SaveOptions) {
        self.result = result
        self.options = options
    }

    // SDK marks NSFilePromiseProviderDelegate's fileNameForType/operationQueue
    // requirements NS_SWIFT_UI_ACTOR (implicit @MainActor), but AppKit's
    // file-provider redemption (NSFileProviderXPCMessenger) calls them on
    // com.apple.FileCoordination — a background queue. Without nonisolated the
    // main-actor executor assertion aborts the app the instant a drop lands on
    // a File-Provider-backed folder (e.g. OneDrive). Sound because these
    // bodies are pure value computation over immutable Sendable state.
    nonisolated func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String
    ) -> String {
        let base = FilenameTemplateRenderer.render(options.template, date: result.capturedAt)
        return base + "." + options.format.fileExtension
    }

    func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        do {
            try ImageWriter.write(result, scaling: options.scaling, format: options.format, to: url)
            dragLog.info("promise redeemed at \(url.path)")
            completionHandler(nil)
        } catch {
            dragLog.error("promise write failed: \(error)")
            completionHandler(error)
        }
    }

    nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        queue
    }
}

/// Redeems a recording's file promise by MOVING the temp file to the drop
/// destination — the bytes are already encoded, and the move doubles as
/// the temp cleanup. An unredeemed promise leaves the temp file in place.
final class RecordingPromiseDelegate: NSObject, NSFilePromiseProviderDelegate {
    private let recording: RecordingResult
    private let options: SaveOptions
    private let queue = OperationQueue()

    init(recording: RecordingResult, options: SaveOptions) {
        self.recording = recording
        self.options = options
    }

    // nonisolated for the same reason as CapturePromiseDelegate above:
    // AppKit invokes this on com.apple.FileCoordination during file-provider
    // redemption, and the SDK's NS_SWIFT_UI_ACTOR annotation would otherwise
    // trip the main-actor executor assertion there. Pure value computation.
    nonisolated func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String
    ) -> String {
        let base = FilenameTemplateRenderer.render(options.template, date: recording.startedAt)
        return base + "." + recording.url.pathExtension
    }

    func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        do {
            try FileManager.default.moveItem(at: recording.url, to: url)
            dragLog.info("recording promise redeemed at \(url.path)")
            completionHandler(nil)
        } catch {
            dragLog.error("recording promise move failed: \(error)")
            completionHandler(error)
        }
    }

    nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        queue
    }
}
