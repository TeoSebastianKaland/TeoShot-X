import SwiftUI
import TeoShotKit

/// The interactive document surface. All geometry decisions (hit-testing,
/// move/resize math) come from TeoShotKit; this view only maps between
/// view coordinates and document points and runs the drag state machine.
/// Drags edit a transient draft rendered in place of the committed layer,
/// and commit as ONE history step on release.
struct EditorCanvas: View {
    var session: EditorSession
    var ui: EditorUIState

    @State private var draft: Annotation?
    @State private var dragMode: DragMode = .idle
    @State private var textDraft: TextDraft?
    @State private var cropDraft: CGRect?
    @FocusState private var textFieldFocused: Bool

    private enum DragMode {
        case idle
        case draw
        case crop(from: CGPoint)
        case move(original: Annotation, from: CGPoint)
        case resize(original: Annotation, handle: ResizeHandle)
        case endpoint(original: Annotation, which: LineEndpoint)
    }

    /// View ↔ document mapping. When cropped, the canvas shows the crop
    /// region, so view coordinates are offset into document space.
    private struct Mapping {
        let visible: CGRect
        let zoom: CGFloat

        func toDoc(_ p: CGPoint) -> CGPoint {
            CGPoint(x: visible.minX + p.x / zoom, y: visible.minY + p.y / zoom)
        }

        func fromDoc(_ p: CGPoint) -> CGPoint {
            CGPoint(x: (p.x - visible.minX) * zoom, y: (p.y - visible.minY) * zoom)
        }

        func fromDoc(_ r: CGRect) -> CGRect {
            CGRect(
                x: (r.minX - visible.minX) * zoom, y: (r.minY - visible.minY) * zoom,
                width: r.width * zoom, height: r.height * zoom
            )
        }
    }

    private struct TextDraft {
        var annotation: TextAnnotation
        var isNew: Bool
    }

    var body: some View {
        let document = session.document
        // The canvas displays the EXPORT renderer's output directly (with
        // the live draft substituted), so preview and export are pixel-
        // identical by construction — including redactions, which sample
        // the composed bitmap and can't be drawn as a vector overlay.
        let displayed = AnnotationRenderer.render(
            document.replacingAnnotations(displayList(in: document))
        ) ?? document.original
        ZStack {
            Color(nsColor: .underPageBackgroundColor)
            Image(decorative: displayed, scale: document.scale)
                .resizable()
                .scaledToFit()
                .overlay(
                    GeometryReader { geo in
                        interactionLayer(viewSize: geo.size, document: document)
                    }
                )
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                .padding(18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: ui.tool) { _, tool in
            commitTextDraft()
            if case .idle = dragMode {} else {
                dragMode = .idle
                draft = nil
            }
            if tool == .highlighter {
                // Pre-warm the session's one OCR pass so word boxes are
                // ready by the first stroke; harmless no-op after the first.
                session.prepareWordSnap()
            }
        }
    }

    // MARK: Layer

    @ViewBuilder
    private func interactionLayer(viewSize: CGSize, document: AnnotationDocument) -> some View {
        let visible = document.cropRect ?? CGRect(origin: .zero, size: document.pointSize)
        let mapping = Mapping(
            visible: visible, zoom: viewSize.width / max(visible.width, 1)
        )
        ZStack(alignment: .topLeading) {
            // The document pixels come from the rendered image below this
            // overlay; Color.clear keeps the gesture layer full-size now
            // that no Canvas child stretches the ZStack.
            Color.clear

            if let cropDraft {
                cropPreview(cropDraft, mapping: mapping, viewSize: viewSize)
            }

            selectionChrome(document: document, mapping: mapping)

            if textDraft != nil {
                textEditor(mapping: mapping)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { location in
            beginEditingText(at: mapping.toDoc(location), in: document)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    handleDragChanged(value, mapping: mapping, document: document)
                }
                .onEnded { value in
                    handleDragEnded(value, mapping: mapping, document: document)
                }
        )
    }

    /// Dim outside the pending crop; the region itself stays clear.
    @ViewBuilder
    private func cropPreview(_ crop: CGRect, mapping: Mapping, viewSize: CGSize) -> some View {
        let viewRect = mapping.fromDoc(crop)
        DimShape(cutout: viewRect)
            .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)
        Rectangle()
            .stroke(Color.white.opacity(0.95), lineWidth: 1.5)
            .frame(width: max(viewRect.width, 1), height: max(viewRect.height, 1))
            .position(x: viewRect.midX, y: viewRect.midY)
            .allowsHitTesting(false)
    }

    /// Committed layers with the live draft substituted (or appended), and
    /// any text currently being edited hidden behind its field.
    private func displayList(in document: AnnotationDocument) -> [Annotation] {
        var list = document.annotations
        if let textDraft, !textDraft.isNew {
            list.removeAll { $0.id == textDraft.annotation.id }
        }
        if let draft {
            if let index = list.firstIndex(where: { $0.id == draft.id }) {
                list[index] = draft
            } else {
                list.append(draft)
            }
        }
        return list
    }

    // MARK: Drag state machine

    private func handleDragChanged(_ value: DragGesture.Value, mapping: Mapping, document: AnnotationDocument) {
        let start = mapping.toDoc(value.startLocation)
        let current = mapping.toDoc(value.location)

        if case .idle = dragMode {
            commitTextDraft()
            switch ui.tool {
            case .select:
                beginSelectDrag(at: start, zoom: mapping.zoom, document: document)
            case .text, .counter:
                return // these place on click (drag end), not drag
            case .crop:
                dragMode = .crop(from: start)
            default:
                draft = newAnnotation(from: start, to: start)
                dragMode = .draw
            }
        }

        switch dragMode {
        case .idle:
            break
        case .crop(let from):
            cropDraft = DisplayGeometry.clamped(
                DisplayGeometry.normalizedRect(from: from, to: current),
                to: mapping.visible
            )
        case .draw:
            let straight = NSEvent.modifierFlags.contains(.shift)
            if case .freehand(var f)? = draft {
                f.points = straight ? [start, current] : f.points + [current]
                draft = .freehand(f)
            } else if case .highlighter(var h)? = draft {
                h.points = straight ? [start, current] : h.points + [current]
                h.snappedRects = snappedRects(for: h)
                draft = .highlighter(h)
            } else if let existing = draft {
                draft = shaped(existing, from: start, to: current)
            }
        case .move(let original, let from):
            draft = AnnotationGeometry.translated(
                original,
                by: CGSize(width: current.x - from.x, height: current.y - from.y)
            )
        case .resize(let original, let handle):
            if let frame = AnnotationGeometry.resizableFrame(of: original) {
                draft = AnnotationGeometry.withResizableFrame(
                    original, ResizeHandle.frame(byMoving: handle, of: frame, to: current)
                )
            }
        case .endpoint(let original, let which):
            draft = AnnotationGeometry.withEndpoint(original, which, at: current)
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value, mapping: Mapping, document: AnnotationDocument) {
        defer {
            dragMode = .idle
            draft = nil
            cropDraft = nil
        }
        let start = mapping.toDoc(value.startLocation)
        let end = mapping.toDoc(value.location)
        let moved = hypot(end.x - start.x, end.y - start.y) >= 3

        switch dragMode {
        case .crop:
            if let cropDraft, cropDraft.width >= 10, cropDraft.height >= 10 {
                session.perform { $0.setCrop(cropDraft) }
                ui.tool = .select
            }
        case .draw:
            guard let draft else { return }
            switch draft {
            case .freehand, .highlighter:
                break // any stroke counts
            default:
                if !moved { return } // stray click with a shape tool
            }
            session.perform { $0.add(draft) }
            ui.selectedID = draft.id
        case .move, .resize, .endpoint:
            guard let draft else { return }
            // Equal-value updates are dropped by DocumentHistory, so a
            // click-without-drag on a shape records nothing.
            session.perform { $0.update(draft) }
        case .idle:
            if ui.tool == .text {
                placeNewText(at: end)
            } else if ui.tool == .counter, !moved {
                var placed: CounterAnnotation?
                session.perform { placed = $0.addCounter(at: end, color: ui.color) }
                ui.selectedID = placed?.id
            } else if ui.tool == .select, !moved {
                // Click on empty space: beginSelectDrag already deselected.
            }
        }
    }

    private func beginSelectDrag(at point: CGPoint, zoom: CGFloat, document: AnnotationDocument) {
        let handleReach = 8 / zoom

        // Handles of the current selection take priority over layer hits.
        if let selectedID = ui.selectedID,
           let selected = document.annotation(id: selectedID) {
            if let (start, end) = AnnotationGeometry.endpoints(of: selected) {
                if hypot(point.x - start.x, point.y - start.y) <= handleReach {
                    dragMode = .endpoint(original: selected, which: .start)
                    return
                }
                if hypot(point.x - end.x, point.y - end.y) <= handleReach {
                    dragMode = .endpoint(original: selected, which: .end)
                    return
                }
            } else if let frame = AnnotationGeometry.resizableFrame(of: selected) {
                for handle in ResizeHandle.allCases {
                    let position = handle.position(in: frame)
                    if hypot(point.x - position.x, point.y - position.y) <= handleReach {
                        dragMode = .resize(original: selected, handle: handle)
                        return
                    }
                }
            }
        }

        if let hit = AnnotationHitTester.annotation(
            at: point, in: document.annotations, tolerance: 6 / zoom
        ) {
            ui.selectedID = hit.id
            dragMode = .move(original: hit, from: point)
        } else {
            ui.selectedID = nil
            dragMode = .idle
        }
    }

    /// Live word-snap for the highlighter draft. nil (freehand) whenever ⌥
    /// forces it, OCR results aren't in yet, or the stroke crosses no word
    /// — the mandatory fallback ladder. Never waits on recognition.
    private func snappedRects(for highlighter: HighlighterAnnotation) -> [CGRect]? {
        guard !NSEvent.modifierFlags.contains(.option),
              let lines = session.wordSnapLines, !lines.isEmpty else { return nil }
        let rects = WordSnap.snapRects(
            stroke: highlighter.points,
            strokeWidth: highlighter.lineWidth,
            lines: lines,
            scale: session.document.scale
        )
        return rects.isEmpty ? nil : rects
    }

    // MARK: New annotations

    private func newAnnotation(from start: CGPoint, to end: CGPoint) -> Annotation? {
        switch ui.tool {
        case .arrow:
            .arrow(ArrowAnnotation(start: start, end: end, color: ui.color, lineWidth: ui.strokeWidth))
        case .line:
            .line(LineAnnotation(start: start, end: end, color: ui.color, lineWidth: ui.strokeWidth))
        case .rectangle:
            .rectangle(RectangleAnnotation(
                rect: rect(start, end), color: ui.color, lineWidth: ui.strokeWidth
            ))
        case .ellipse:
            .ellipse(EllipseAnnotation(
                rect: rect(start, end), color: ui.color, lineWidth: ui.strokeWidth
            ))
        case .freehand:
            .freehand(FreehandAnnotation(points: [start], color: ui.color, lineWidth: ui.strokeWidth))
        case .highlighter:
            // Marker look needs its own defaults: wide stroke, multiply
            // yellow. Recolor via selection if wanted.
            .highlighter(HighlighterAnnotation(points: [start]))
        case .blur:
            .blur(BlurAnnotation(rect: rect(start, end)))
        case .pixelate:
            .pixelate(PixelateAnnotation(rect: rect(start, end)))
        case .select, .text, .counter, .crop:
            nil
        }
    }

    private func shaped(_ annotation: Annotation, from start: CGPoint, to end: CGPoint) -> Annotation {
        switch annotation {
        case .arrow(var a): a.start = start; a.end = end; return .arrow(a)
        case .line(var a): a.start = start; a.end = end; return .line(a)
        case .rectangle(var a): a.rect = rect(start, end); return .rectangle(a)
        case .ellipse(var a): a.rect = rect(start, end); return .ellipse(a)
        case .blur(var a): a.rect = rect(start, end); return .blur(a)
        case .pixelate(var a): a.rect = rect(start, end); return .pixelate(a)
        default: return annotation
        }
    }

    private func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        DisplayGeometry.normalizedRect(from: a, to: b)
    }

    // MARK: Text editing

    private func placeNewText(at point: CGPoint) {
        let annotation = TextAnnotation(
            text: "", origin: point, fontSize: ui.fontSize, color: ui.color
        )
        textDraft = TextDraft(annotation: annotation, isNew: true)
        ui.isEditingText = true
        ui.selectedID = nil
        textFieldFocused = true
    }

    private func beginEditingText(at point: CGPoint, in document: AnnotationDocument) {
        guard ui.tool == .select,
              case .text(let existing)? = AnnotationHitTester.annotation(
                  at: point, in: document.annotations, tolerance: 6
              )
        else { return }
        commitTextDraft()
        textDraft = TextDraft(annotation: existing, isNew: false)
        ui.isEditingText = true
        ui.selectedID = nil
        textFieldFocused = true
    }

    private func commitTextDraft() {
        guard let current = textDraft else { return }
        textDraft = nil
        ui.isEditingText = false
        textFieldFocused = false

        let text = current.annotation.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if current.isNew {
            guard !text.isEmpty else { return }
            session.perform { $0.add(.text(current.annotation)) }
            ui.selectedID = current.annotation.id
        } else if text.isEmpty {
            session.perform { $0.remove(id: current.annotation.id) }
        } else {
            session.perform { $0.update(.text(current.annotation)) }
        }
    }

    private func cancelTextDraft() {
        textDraft = nil
        ui.isEditingText = false
        textFieldFocused = false
    }

    @ViewBuilder
    private func textEditor(mapping: Mapping) -> some View {
        if let current = textDraft {
            let zoom = mapping.zoom
            let bounds = AnnotationRenderer.bounds(of: current.annotation)
            let viewOrigin = mapping.fromDoc(current.annotation.origin)
            let fieldWidth = max(bounds.width * zoom + 40, 120)
            TextField("Text", text: Binding(
                get: { textDraft?.annotation.text ?? "" },
                set: { textDraft?.annotation.text = $0 }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: current.annotation.fontSize * zoom, weight: .medium))
            .foregroundStyle(color(current.annotation.color))
            .frame(width: fieldWidth)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.accentColor.opacity(0.7), lineWidth: 1)
                    .background(Color.black.opacity(0.15))
            )
            .position(
                x: viewOrigin.x + fieldWidth / 2,
                y: viewOrigin.y + (bounds.height * zoom) / 2
            )
            .focused($textFieldFocused)
            .onSubmit { commitTextDraft() }
            .onExitCommand { cancelTextDraft() }
        }
    }

    // MARK: Selection chrome

    @ViewBuilder
    private func selectionChrome(document: AnnotationDocument, mapping: Mapping) -> some View {
        if textDraft == nil,
           let selectedID = ui.selectedID,
           let selected = draft?.id == ui.selectedID ? draft : document.annotation(id: selectedID) {
            let bbox = mapping.fromDoc(AnnotationGeometry.boundingRect(of: selected))

            Rectangle()
                .stroke(Color.accentColor.opacity(0.9), lineWidth: 1.5)
                .frame(width: max(bbox.width, 2), height: max(bbox.height, 2))
                .position(x: bbox.midX, y: bbox.midY)
                .allowsHitTesting(false)

            if let (start, end) = AnnotationGeometry.endpoints(of: selected) {
                handleDot(at: mapping.fromDoc(start), round: true)
                handleDot(at: mapping.fromDoc(end), round: true)
            } else if let frame = AnnotationGeometry.resizableFrame(of: selected) {
                ForEach(ResizeHandle.allCases, id: \.rawValue) { handle in
                    handleDot(at: mapping.fromDoc(handle.position(in: frame)), round: false)
                }
            }
        }
    }

    private func handleDot(at point: CGPoint, round: Bool) -> some View {
        Group {
            if round {
                Circle().fill(.white)
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 1.5))
            } else {
                Rectangle().fill(.white)
                    .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1.5))
            }
        }
        .frame(width: 9, height: 9)
        .shadow(color: .black.opacity(0.3), radius: 1.5)
        .position(point)
        .allowsHitTesting(false)
    }

    private func color(_ c: AnnotationColor) -> Color {
        Color(red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }
}
