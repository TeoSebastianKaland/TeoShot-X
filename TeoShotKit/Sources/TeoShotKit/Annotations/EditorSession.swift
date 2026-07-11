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

    // MARK: Highlighter word-snap

    /// OCR word/line boxes for `document.original` (image-space pixels).
    /// nil until recognition finishes; [] means it ran and found nothing
    /// (or failed) — the highlighter stays freehand either way. `original`
    /// is immutable, so one pass is valid for the whole session.
    public private(set) var wordSnapLines: [RecognizedLine]?
    private var wordSnapTask: Task<Void, Never>?

    /// Kicks the session's single background OCR pass; idempotent, never
    /// blocks. The canvas calls this when the highlighter tool is picked so
    /// boxes are usually ready before the first stroke ends.
    public func prepareWordSnap() {
        guard wordSnapTask == nil else { return }
        let image = document.original
        wordSnapTask = Task { [weak self] in
            let lines = (try? await TextRecognizer.recognize(in: image)) ?? []
            self?.wordSnapLines = lines
        }
    }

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
