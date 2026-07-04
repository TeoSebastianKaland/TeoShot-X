import CoreGraphics
import Foundation
import Observation

/// One open editor: observable state over a DocumentHistory plus the
/// capture metadata needed to export through the normal save pipeline.
/// Lives in the Kit so undo routing and flattening are unit-testable;
/// the editor window is a thin shell over this.
@Observable @MainActor
public final class EditorSession {
    public private(set) var history: DocumentHistory
    public let capturedAt: Date
    public let sourceKind: CaptureKind

    public init(result: CaptureResult) {
        history = DocumentHistory(
            document: AnnotationDocument(original: result.image, scale: result.scale)
        )
        capturedAt = result.capturedAt
        sourceKind = result.kind
    }

    /// A session over a reopened project — full history starts fresh but
    /// every annotation and the crop are live and editable.
    public init(project: ProjectFile.LoadedProject) {
        history = DocumentHistory(document: project.document)
        capturedAt = project.capturedAt
        sourceKind = project.kind
    }

    public func saveProject(to url: URL) throws {
        try ProjectFile.write(
            document: history.document,
            capturedAt: capturedAt,
            kind: sourceKind,
            to: url
        )
    }

    public var document: AnnotationDocument { history.document }
    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }

    public func perform(_ mutation: (inout AnnotationDocument) -> Void) {
        history.perform(mutation)
    }

    public func undo() { history.undo() }
    public func redo() { history.redo() }

    /// Flattens for export. Keeps the capture's own timestamp and kind so
    /// the saved file is named for when the capture was taken.
    public func flattened() -> CaptureResult? {
        guard let image = AnnotationRenderer.render(document) else { return nil }
        return CaptureResult(
            image: image,
            scale: document.scale,
            displayID: nil,
            capturedAt: capturedAt,
            kind: sourceKind
        )
    }
}
