import CoreGraphics
import Foundation

// All geometry is in DOCUMENT POINT SPACE: origin at the top-left of the
// original capture, y down, units of points (pixels / scale). The canvas
// and the renderer share this space, so what you drag is what exports.

public struct ArrowAnnotation: Codable, Equatable, Sendable {
    public var id: UUID
    public var start: CGPoint
    /// The head is drawn at `end`.
    public var end: CGPoint
    public var color: AnnotationColor
    public var lineWidth: CGFloat

    public init(
        id: UUID = UUID(), start: CGPoint, end: CGPoint,
        color: AnnotationColor = .annotationRed, lineWidth: CGFloat = 4
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.color = color
        self.lineWidth = lineWidth
    }
}

public struct LineAnnotation: Codable, Equatable, Sendable {
    public var id: UUID
    public var start: CGPoint
    public var end: CGPoint
    public var color: AnnotationColor
    public var lineWidth: CGFloat

    public init(
        id: UUID = UUID(), start: CGPoint, end: CGPoint,
        color: AnnotationColor = .annotationRed, lineWidth: CGFloat = 4
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.color = color
        self.lineWidth = lineWidth
    }
}

public struct RectangleAnnotation: Codable, Equatable, Sendable {
    public var id: UUID
    public var rect: CGRect
    public var color: AnnotationColor
    public var lineWidth: CGFloat
    /// nil = outline only.
    public var fill: AnnotationColor?

    public init(
        id: UUID = UUID(), rect: CGRect,
        color: AnnotationColor = .annotationRed, lineWidth: CGFloat = 4,
        fill: AnnotationColor? = nil
    ) {
        self.id = id
        self.rect = rect
        self.color = color
        self.lineWidth = lineWidth
        self.fill = fill
    }
}

public struct EllipseAnnotation: Codable, Equatable, Sendable {
    public var id: UUID
    public var rect: CGRect
    public var color: AnnotationColor
    public var lineWidth: CGFloat
    public var fill: AnnotationColor?

    public init(
        id: UUID = UUID(), rect: CGRect,
        color: AnnotationColor = .annotationRed, lineWidth: CGFloat = 4,
        fill: AnnotationColor? = nil
    ) {
        self.id = id
        self.rect = rect
        self.color = color
        self.lineWidth = lineWidth
        self.fill = fill
    }
}

public struct FreehandAnnotation: Codable, Equatable, Sendable {
    public var id: UUID
    public var points: [CGPoint]
    public var color: AnnotationColor
    public var lineWidth: CGFloat

    public init(
        id: UUID = UUID(), points: [CGPoint],
        color: AnnotationColor = .annotationRed, lineWidth: CGFloat = 4
    ) {
        self.id = id
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
    }
}

public struct HighlighterAnnotation: Codable, Equatable, Sendable {
    public var id: UUID
    public var points: [CGPoint]
    public var color: AnnotationColor
    public var lineWidth: CGFloat
    /// Word-snapped highlight bars (document points), one per text line the
    /// stroke crossed. nil = freehand marker over `points`, exactly the
    /// pre-snap behavior — and what any pre-snap project file decodes to.
    public var snappedRects: [CGRect]?

    public init(
        id: UUID = UUID(), points: [CGPoint],
        color: AnnotationColor = .highlighterYellow, lineWidth: CGFloat = 18,
        snappedRects: [CGRect]? = nil
    ) {
        self.id = id
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
        self.snappedRects = snappedRects
    }
}

public struct TextAnnotation: Codable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    /// Top-left corner of the first line.
    public var origin: CGPoint
    public var fontSize: CGFloat
    public var color: AnnotationColor

    public init(
        id: UUID = UUID(), text: String, origin: CGPoint,
        fontSize: CGFloat = 18, color: AnnotationColor = .annotationRed
    ) {
        self.id = id
        self.text = text
        self.origin = origin
        self.fontSize = fontSize
        self.color = color
    }
}

public struct CounterAnnotation: Codable, Equatable, Sendable {
    public var id: UUID
    public var center: CGPoint
    /// Managed by AnnotationDocument: assigned on add, compacted on remove.
    public var number: Int
    public var color: AnnotationColor
    public var diameter: CGFloat

    public init(
        id: UUID = UUID(), center: CGPoint, number: Int,
        color: AnnotationColor = .annotationRed, diameter: CGFloat = 28
    ) {
        self.id = id
        self.center = center
        self.number = number
        self.color = color
        self.diameter = diameter
    }
}

public struct BlurAnnotation: Codable, Equatable, Sendable {
    public var id: UUID
    public var rect: CGRect
    public var radius: CGFloat

    public init(id: UUID = UUID(), rect: CGRect, radius: CGFloat = 12) {
        self.id = id
        self.rect = rect
        self.radius = radius
    }
}

public struct PixelateAnnotation: Codable, Equatable, Sendable {
    public var id: UUID
    public var rect: CGRect
    /// Block edge length in points.
    public var blockSize: CGFloat

    public init(id: UUID = UUID(), rect: CGRect, blockSize: CGFloat = 8) {
        self.id = id
        self.rect = rect
        self.blockSize = blockSize
    }
}

/// One layer in the annotation stack. Value type end to end: snapshots of
/// `[Annotation]` are what the undo history stores.
public enum Annotation: Codable, Equatable, Identifiable, Sendable {
    case arrow(ArrowAnnotation)
    case line(LineAnnotation)
    case rectangle(RectangleAnnotation)
    case ellipse(EllipseAnnotation)
    case freehand(FreehandAnnotation)
    case highlighter(HighlighterAnnotation)
    case text(TextAnnotation)
    case counter(CounterAnnotation)
    case blur(BlurAnnotation)
    case pixelate(PixelateAnnotation)

    public var id: UUID {
        switch self {
        case .arrow(let a): a.id
        case .line(let a): a.id
        case .rectangle(let a): a.id
        case .ellipse(let a): a.id
        case .freehand(let a): a.id
        case .highlighter(let a): a.id
        case .text(let a): a.id
        case .counter(let a): a.id
        case .blur(let a): a.id
        case .pixelate(let a): a.id
        }
    }
}
