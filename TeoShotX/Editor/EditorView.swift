import SwiftUI
import TeoShotKit

/// The editor chrome: tool strip on top, canvas below. Tools activate in
/// Slice 3+; the strip is fully designed now so the editor reads as a
/// finished surface, not a placeholder.
struct EditorView: View {
    var session: EditorSession
    var onSave: () -> Void
    var onCopy: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            EditorCanvas(session: session)
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 14) {
            toolGroup([
                ("cursorarrow", "Select"),
                ("arrow.up.right", "Arrow"),
                ("line.diagonal", "Line"),
                ("rectangle", "Rectangle"),
                ("circle", "Ellipse"),
                ("scribble.variable", "Freehand"),
                ("highlighter", "Highlighter"),
                ("textformat", "Text"),
                ("1.circle", "Counter"),
            ])

            toolGroup([
                ("drop.halffull", "Blur"),
                ("squareshape.split.3x3", "Pixelate"),
                ("crop", "Crop"),
            ])

            Spacer()

            HStack(spacing: 4) {
                Button { session.undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(!session.canUndo)
                .help("Undo (⌘Z)")
                Button { session.redo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(!session.canRedo)
                .help("Redo (⇧⌘Z)")
            }
            .buttonStyle(.borderless)

            Divider().frame(height: 20)

            Button("Copy", systemImage: "doc.on.doc") { onCopy() }
                .buttonStyle(.bordered)
                .help("Copy the annotated image")
            Button("Save", systemImage: "square.and.arrow.down") { onSave() }
                .buttonStyle(.borderedProminent)
                .help("Save and close (⌘S)")
        }
        .padding(.horizontal, 14)
        .frame(height: 55)
        .background(.bar)
    }

    private func toolGroup(_ tools: [(symbol: String, name: String)]) -> some View {
        HStack(spacing: 2) {
            ForEach(tools, id: \.symbol) { tool in
                Button {} label: {
                    Image(systemName: tool.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 30, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(true)
                .help("\(tool.name) — arrives with the tool slices")
                .accessibilityLabel(tool.name)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}

/// The document surface: the untouched original bitmap with the layer
/// stack drawn over it by the SAME Kit renderer the export path uses.
private struct EditorCanvas: View {
    var session: EditorSession

    var body: some View {
        let document = session.document
        ZStack {
            Color(nsColor: .underPageBackgroundColor)
            Image(decorative: document.original, scale: document.scale)
                .resizable()
                .scaledToFit()
                .overlay(
                    Canvas { context, size in
                        let zoom = size.width / document.pointSize.width
                        context.withCGContext { cg in
                            cg.scaleBy(x: zoom, y: zoom)
                            AnnotationRenderer.draw(document.annotations, in: cg)
                        }
                    }
                )
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                .padding(18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
