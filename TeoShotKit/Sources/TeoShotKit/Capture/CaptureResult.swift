import CoreGraphics
import Foundation

/// The product of every capture: an immutable bitmap plus the metadata the
/// rest of the pipeline needs (file naming, retina scaling, overlay display).
/// CGImage is immutable, so cross-actor transfer is safe.
public struct CaptureResult: @unchecked Sendable {
    public let image: CGImage
    /// Pixels per point of the source display (2 on Retina).
    public let scale: CGFloat
    /// The display the capture came from, when there is a single meaningful one.
    public let displayID: CGDirectDisplayID?
    public let capturedAt: Date
    public let kind: CaptureKind

    public init(
        image: CGImage,
        scale: CGFloat,
        displayID: CGDirectDisplayID? = nil,
        capturedAt: Date = Date(),
        kind: CaptureKind
    ) {
        self.image = image
        self.scale = scale
        self.displayID = displayID
        self.capturedAt = capturedAt
        self.kind = kind
    }

    public var pixelSize: CGSize {
        CGSize(width: image.width, height: image.height)
    }

    /// Size in points, i.e. what the capture occupied on screen.
    public var pointSize: CGSize {
        CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }
}
