import CoreGraphics

/// Style rewrites, used both for "apply to selection" and for reading a
/// selection's current style back into the controls.
public enum AnnotationStyling {
    public static func withColor(_ annotation: Annotation, _ color: AnnotationColor) -> Annotation {
        switch annotation {
        case .arrow(var a): a.color = color; return .arrow(a)
        case .line(var a): a.color = color; return .line(a)
        case .rectangle(var a): a.color = color; return .rectangle(a)
        case .ellipse(var a): a.color = color; return .ellipse(a)
        case .freehand(var a): a.color = color; return .freehand(a)
        case .highlighter(var a): a.color = color; return .highlighter(a)
        case .text(var a): a.color = color; return .text(a)
        case .counter(var a): a.color = color; return .counter(a)
        case .blur, .pixelate: return annotation
        }
    }

    public static func withLineWidth(_ annotation: Annotation, _ width: CGFloat) -> Annotation {
        switch annotation {
        case .arrow(var a): a.lineWidth = width; return .arrow(a)
        case .line(var a): a.lineWidth = width; return .line(a)
        case .rectangle(var a): a.lineWidth = width; return .rectangle(a)
        case .ellipse(var a): a.lineWidth = width; return .ellipse(a)
        case .freehand(var a): a.lineWidth = width; return .freehand(a)
        case .highlighter(var a): a.lineWidth = width; return .highlighter(a)
        case .text, .counter, .blur, .pixelate: return annotation
        }
    }

    public static func withFontSize(_ annotation: Annotation, _ size: CGFloat) -> Annotation {
        guard case .text(var a) = annotation else { return annotation }
        a.fontSize = size
        return .text(a)
    }
}
