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
    private var activePromiseDelegate: CapturePromiseDelegate?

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

        let promiseDelegate = CapturePromiseDelegate(result: item.result, options: options)
        activePromiseDelegate = promiseDelegate
        let fileType = options.format == .png ? UTType.png : UTType.jpeg
        let provider = NSFilePromiseProvider(fileType: fileType.identifier, delegate: promiseDelegate)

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
        activePromiseDelegate = nil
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

    func filePromiseProvider(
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

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        queue
    }
}
