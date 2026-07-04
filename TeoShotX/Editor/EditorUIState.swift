import Foundation
import Observation
import TeoShotKit

enum EditorTool: Hashable {
    case select, arrow, line, rectangle, ellipse, freehand, highlighter, text, counter, blur, pixelate, crop
}

/// Editor UI state shared between the toolbar, the canvas, and the window
/// controller's key handling. Pure state — mutations of the document
/// itself always go through the session.
@Observable @MainActor
final class EditorUIState {
    var tool: EditorTool = .select
    var selectedID: UUID?
    /// True while a text field is capturing keystrokes; the window's key
    /// monitor must not swallow Delete/Esc then.
    var isEditingText = false

    // Style defaults for new annotations; also applied to the selection.
    var color: AnnotationColor = .annotationRed
    var strokeWidth: CGFloat = 4
    var fontSize: CGFloat = 18
}
