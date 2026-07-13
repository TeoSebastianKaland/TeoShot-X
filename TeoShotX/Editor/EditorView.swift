import SwiftUI
import TeoShotKit

/// The editor chrome: tool strip on top, canvas below. Redaction and crop
/// activate in Slices 4/6; everything else is live.
struct EditorView: View {
    var session: EditorSession
    var ui: EditorUIState
    var onSave: () -> Void
    var onCopy: () -> Void
    var onSaveProject: () -> Void
    var onDone: () -> Void

    @State private var showsColorPopover = false

    private static let palette: [AnnotationColor] = [
        .annotationRed,
        AnnotationColor(red: 1.0, green: 0.58, blue: 0.11), // orange
        AnnotationColor(red: 1.0, green: 0.83, blue: 0.15), // yellow
        AnnotationColor(red: 0.22, green: 0.78, blue: 0.35), // green
        AnnotationColor(red: 0.12, green: 0.51, blue: 0.98), // blue
        .black,
        .white,
    ]

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            EditorCanvas(session: session, ui: ui)
        }
    }

    // MARK: Toolbar

    /// Adaptive action labels: the full-label row is used whenever its
    /// natural width fits (measured floor ~930pt); below that the actions
    /// switch to icon-only so nothing is ever truncated to "…" or clipped
    /// off the trailing edge. ViewThatFits keys off the row's own ideal
    /// width, so the switch point tracks future toolbar changes for free.
    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            toolbarRow(compactActions: false)
            toolbarRow(compactActions: true)
        }
        .padding(.horizontal, 14)
        .frame(height: 55)
        .background(.bar)
    }

    private func toolbarRow(compactActions: Bool) -> some View {
        HStack(spacing: 12) {
            toolGroup([
                (.select, "cursorarrow", "Select"),
                (.arrow, "arrow.up.right", "Arrow"),
                (.line, "line.diagonal", "Line"),
                (.rectangle, "rectangle", "Rectangle"),
                (.ellipse, "circle", "Ellipse"),
                (.freehand, "scribble.variable", "Freehand"),
                (.highlighter, "highlighter", "Highlighter"),
                (.text, "textformat", "Text"),
                (.counter, "1.circle", "Counter"),
            ])

            toolGroup([
                (.blur, "drop.halffull", "Blur"),
                (.pixelate, "squareshape.split.3x3", "Pixelate"),
                (.crop, "crop", "Crop"),
            ])

            Divider().frame(height: 20)

            styleControls

            Spacer()

            HStack(spacing: 4) {
                Button {
                    if let selectedID = ui.selectedID {
                        session.perform { $0.remove(id: selectedID) }
                        ui.selectedID = nil
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(ui.selectedID == nil)
                .help("Delete selection (⌫)")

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

            Menu {
                Button { onSaveProject() } label: {
                    Label("Save Project…", systemImage: "archivebox")
                }
                .help("Save Project… (re-editable .teoshot)")
                .accessibilityLabel("Save Project")
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .buttonStyle(.bordered)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions")

            if compactActions {
                Button { onCopy() } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .help("Copy the annotated image")
                .accessibilityLabel("Copy")
                Button { onSave() } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .help("Save and close (⌘S)")
                .accessibilityLabel("Save")
                Button { onDone() } label: {
                    Image(systemName: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .help("Bake annotations and send back to Quick Access")
                .accessibilityLabel("Done")
            } else {
                Button("Copy", systemImage: "doc.on.doc") { onCopy() }
                    .buttonStyle(.bordered)
                    .help("Copy the annotated image")
                Button("Save", systemImage: "square.and.arrow.down") { onSave() }
                    .buttonStyle(.bordered)
                    .help("Save and close (⌘S)")
                Button("Done", systemImage: "checkmark") { onDone() }
                    .buttonStyle(.borderedProminent)
                    .help("Bake annotations and send back to Quick Access")
            }
        }
    }

    private func toolGroup(_ tools: [(tool: EditorTool, symbol: String, name: String)]) -> some View {
        HStack(spacing: 2) {
            ForEach(tools, id: \.symbol) { entry in
                let isActive = ui.tool == entry.tool
                Button {
                    ui.tool = entry.tool
                    if entry.tool != .select {
                        ui.selectedID = nil
                    }
                } label: {
                    Image(systemName: entry.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 30, height: 26)
                        .contentShape(Rectangle())
                        .foregroundStyle(isActive ? Color.white : Color.primary)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isActive ? Color.accentColor : .clear)
                        )
                }
                .buttonStyle(.borderless)
                .help(entry.name)
                .accessibilityLabel(entry.name)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private func disabledToolGroup(_ tools: [(symbol: String, help: String)]) -> some View {
        HStack(spacing: 2) {
            ForEach(tools, id: \.symbol) { entry in
                Button {} label: {
                    Image(systemName: entry.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 30, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(true)
                .help(entry.help)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    // MARK: Style controls

    private var selectedAnnotation: Annotation? {
        ui.selectedID.flatMap { session.document.annotation(id: $0) }
    }

    private var styleControls: some View {
        HStack(spacing: 10) {
            colorWell

            Menu {
                ForEach([2, 3, 4, 6, 8], id: \.self) { width in
                    Button("\(width) pt") { applyStrokeWidth(CGFloat(width)) }
                }
            } label: {
                Label("\(Int(ui.strokeWidth)) pt", systemImage: "lineweight")
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Stroke width")

            if ui.tool == .text || isTextSelected {
                Menu {
                    ForEach([14, 18, 24, 32, 44], id: \.self) { size in
                        Button("\(size) pt") { applyFontSize(CGFloat(size)) }
                    }
                } label: {
                    Label("\(Int(ui.fontSize)) pt", systemImage: "textformat.size")
                        .font(.system(size: 12))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Text size")
            }

            if ui.tool == .crop {
                Button("Remove Crop") {
                    session.perform { $0.setCrop(nil) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(session.document.cropRect == nil)
                .help("Restore the full capture")
            }
        }
    }

    private var isTextSelected: Bool {
        if case .text = selectedAnnotation { true } else { false }
    }

    /// The palette collapsed behind one well (toolbar-width diet so the
    /// trailing actions keep their labels): the well always shows the
    /// active color without opening; one click opens, one click picks.
    private var colorWell: some View {
        Button {
            showsColorPopover.toggle()
        } label: {
            Circle()
                .fill(Color(red: ui.color.red, green: ui.color.green, blue: ui.color.blue))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.plain)
        .help("Annotation color")
        .accessibilityLabel("Annotation color")
        .popover(isPresented: $showsColorPopover, arrowEdge: .bottom) {
            HStack(spacing: 8) {
                ForEach(Array(Self.palette.enumerated()), id: \.offset) { _, swatch in
                    swatchButton(swatch)
                }
            }
            .padding(12)
        }
    }

    private func swatchButton(_ swatch: AnnotationColor) -> some View {
        let isCurrent = swatch == ui.color
        return Button {
            ui.color = swatch
            if let selected = selectedAnnotation {
                session.perform { $0.update(AnnotationStyling.withColor(selected, swatch)) }
            }
            // Pick-and-done: the popover closes on selection.
            showsColorPopover = false
        } label: {
            Circle()
                .fill(Color(red: swatch.red, green: swatch.green, blue: swatch.blue))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                .overlay(
                    Circle()
                        .strokeBorder(Color.accentColor, lineWidth: isCurrent ? 2 : 0)
                        .padding(-2.5)
                )
                .frame(width: 14, height: 14)
        }
        .buttonStyle(.plain)
    }

    private func applyStrokeWidth(_ width: CGFloat) {
        ui.strokeWidth = width
        if let selected = selectedAnnotation {
            session.perform { $0.update(AnnotationStyling.withLineWidth(selected, width)) }
        }
    }

    private func applyFontSize(_ size: CGFloat) {
        ui.fontSize = size
        if let selected = selectedAnnotation {
            session.perform { $0.update(AnnotationStyling.withFontSize(selected, size)) }
        }
    }
}
