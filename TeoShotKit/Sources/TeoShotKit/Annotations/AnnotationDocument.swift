import CoreGraphics
import Foundation

/// A capture plus its annotation stack. NON-DESTRUCTIVE by construction:
/// `original` is immutable and never redrawn into; every edit is a value
/// change to `annotations` or `cropRect`, re-rendered each frame. CGImage
/// is immutable, so cross-actor transfer is safe.
public struct AnnotationDocument: @unchecked Sendable {
    /// The captured bitmap. Never mutated by anything in this module.
    public let original: CGImage
    /// Pixels per point of the source capture.
    public let scale: CGFloat
    public private(set) var annotations: [Annotation]
    /// Visible region in document points; nil = uncropped. Document state,
    /// not pixels — clearing it restores the full capture.
    public private(set) var cropRect: CGRect?

    public init(
        original: CGImage,
        scale: CGFloat,
        annotations: [Annotation] = [],
        cropRect: CGRect? = nil
    ) {
        self.original = original
        self.scale = scale
        self.annotations = annotations
        self.cropRect = cropRect.map { Self.clamped($0, toPointSize: Self.pointSize(of: original, scale: scale)) }
    }

    public var pointSize: CGSize { Self.pointSize(of: original, scale: scale) }

    public func annotation(id: UUID) -> Annotation? {
        annotations.first { $0.id == id }
    }

    /// A copy with a different layer list — the canvas uses this to render
    /// its live draft through the same renderer as export.
    public func replacingAnnotations(_ list: [Annotation]) -> AnnotationDocument {
        AnnotationDocument(original: original, scale: scale, annotations: list, cropRect: cropRect)
    }

    // MARK: Mutations

    public mutating func add(_ annotation: Annotation) {
        annotations.append(annotation)
    }

    /// Adds a counter with the next free number.
    @discardableResult
    public mutating func addCounter(
        at center: CGPoint,
        color: AnnotationColor = .annotationRed,
        diameter: CGFloat = 28
    ) -> CounterAnnotation {
        let next = (counters().map(\.number).max() ?? 0) + 1
        let counter = CounterAnnotation(center: center, number: next, color: color, diameter: diameter)
        annotations.append(.counter(counter))
        return counter
    }

    /// Replaces the annotation with the same id; no-op if the id is gone.
    public mutating func update(_ annotation: Annotation) {
        guard let index = annotations.firstIndex(where: { $0.id == annotation.id }) else { return }
        annotations[index] = annotation
    }

    public mutating func remove(id: UUID) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        let wasCounter = if case .counter = annotations[index] { true } else { false }
        annotations.remove(at: index)
        if wasCounter {
            renumberCounters()
        }
    }

    /// Moves a layer to a new index in the stack (0 = drawn first/bottom).
    public mutating func move(id: UUID, toIndex newIndex: Int) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        let annotation = annotations.remove(at: index)
        annotations.insert(annotation, at: min(max(newIndex, 0), annotations.count))
    }

    /// Clamps into the document; nil clears the crop. An empty intersection
    /// is treated as clearing.
    public mutating func setCrop(_ rect: CGRect?) {
        guard let rect else {
            cropRect = nil
            return
        }
        let clamped = Self.clamped(rect, toPointSize: pointSize)
        cropRect = clamped.isEmpty ? nil : clamped
    }

    // MARK: Counters

    public func counters() -> [CounterAnnotation] {
        annotations.compactMap {
            if case .counter(let counter) = $0 { counter } else { nil }
        }
    }

    /// Compacts counter numbers to 1…n, preserving their existing order.
    private mutating func renumberCounters() {
        let ordered = counters().sorted { $0.number < $1.number }
        for (offset, counter) in ordered.enumerated() where counter.number != offset + 1 {
            var renumbered = counter
            renumbered.number = offset + 1
            update(.counter(renumbered))
        }
    }

    // MARK: Helpers

    private static func pointSize(of image: CGImage, scale: CGFloat) -> CGSize {
        CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }

    private static func clamped(_ rect: CGRect, toPointSize size: CGSize) -> CGRect {
        let bounds = CGRect(origin: .zero, size: size)
        let intersection = rect.intersection(bounds)
        return intersection.isNull ? .zero : intersection
    }
}

extension AnnotationDocument: Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.original === rhs.original
            && lhs.scale == rhs.scale
            && lhs.annotations == rhs.annotations
            && lhs.cropRect == rhs.cropRect
    }
}
