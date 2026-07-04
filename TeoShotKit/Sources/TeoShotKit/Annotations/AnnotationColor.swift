import CoreGraphics

/// Pure RGBA color for the annotation model — Codable and AppKit-free so
/// the model serializes identically everywhere. Components are sRGB, 0…1.
public struct AnnotationColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// The out-of-the-box annotation red.
    public static let annotationRed = AnnotationColor(red: 0.92, green: 0.20, blue: 0.16)
    public static let black = AnnotationColor(red: 0, green: 0, blue: 0)
    public static let white = AnnotationColor(red: 1, green: 1, blue: 1)
    /// Marker yellow; drawn with multiply blend by the highlighter.
    public static let highlighterYellow = AnnotationColor(red: 1, green: 0.9, blue: 0.16)
}
