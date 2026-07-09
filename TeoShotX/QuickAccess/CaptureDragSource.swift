import AppKit
import OSLog
import SwiftUI
import TeoShotKit
import UniformTypeIdentifiers

private let dragLog = Logger(subsystem: "com.teokaland.TeoShotX", category: "drag")

/// Transparent AppKit layer over a card's thumbnail that turns a drag into
/// a Finder-compatible file promise. The file is written only when the
/// promise is redeemed at the drop destination.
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
        dragLog.info("starting drag session")

        let promiseDelegate: NSFilePromiseProviderDelegate
        let fileType: UTType
        switch item.payload {
        case .image(let result):
            promiseDelegate = CapturePromiseDelegate(result: result, options: options)
            fileType = options.format == .png ? UTType.png : UTType.jpeg
        case .video(let recording):
            promiseDelegate = RecordingPromiseDelegate(recording: recording, options: options)
            fileType = UTType.mpeg4Movie
        }
        let provider = NSFilePromiseProvider(fileType: fileType.identifier, delegate: promiseDelegate)
        // NSFilePromiseProvider holds its delegate WEAKLY, and the promise is
        // redeemed asynchronously AFTER the drag session ends — anchor the
        // delegate to the provider's strong userInfo so it lives exactly as
        // long as the pasteboard needs it. (Previously a stored property
        // released in draggingSession(_:endedAt:) — a race redemption merely
        // kept winning.)
        provider.userInfo = promiseDelegate

        let dragItem = NSDraggingItem(pasteboardWriter: provider)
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
