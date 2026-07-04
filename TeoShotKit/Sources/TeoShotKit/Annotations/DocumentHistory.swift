import CoreGraphics
import Foundation

/// Snapshot-based undo/redo over the document's value-type state. Every
/// mutation goes through `perform`, so coverage is structural: anything
/// that changes annotations or crop is undoable, including mutations that
/// cascade (counter renumbering).
public struct DocumentHistory: Equatable {
    public private(set) var document: AnnotationDocument

    private struct Snapshot: Equatable {
        var annotations: [Annotation]
        var cropRect: CGRect?

        init(of document: AnnotationDocument) {
            annotations = document.annotations
            cropRect = document.cropRect
        }
    }

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []

    public init(document: AnnotationDocument) {
        self.document = document
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Runs a mutation as one undo step. A mutation that changes nothing
    /// records nothing.
    public mutating func perform(_ mutate: (inout AnnotationDocument) -> Void) {
        let before = Snapshot(of: document)
        mutate(&document)
        guard Snapshot(of: document) != before else { return }
        undoStack.append(before)
        redoStack.removeAll()
    }

    public mutating func undo() {
        guard let snapshot = undoStack.popLast() else { return }
        redoStack.append(Snapshot(of: document))
        restore(snapshot)
    }

    public mutating func redo() {
        guard let snapshot = redoStack.popLast() else { return }
        undoStack.append(Snapshot(of: document))
        restore(snapshot)
    }

    private mutating func restore(_ snapshot: Snapshot) {
        document = AnnotationDocument(
            original: document.original,
            scale: document.scale,
            annotations: snapshot.annotations,
            cropRect: snapshot.cropRect
        )
    }
}
