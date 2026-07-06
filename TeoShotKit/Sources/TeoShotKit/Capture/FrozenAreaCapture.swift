import CoreGraphics
import Foundation

/// Area capture from a frozen moment: crops the pre-captured fullscreen
/// backdrop instead of re-hitting ScreenCaptureKit, so the result shows
/// the screen as it was when the overlay opened — not whatever it changed
/// to during selection. The backdrop was taken through the normal still
/// pipeline, so window exclusions (webcam bubble, pins) already apply.
public struct FrozenAreaCapture: Capturable {
    public let kind: CaptureKind = .area

    private let source: CaptureResult
    /// Display-local, top-left origin, whole points — the same space the
    /// live AreaCapture uses.
    private let sourceRect: CGRect

    public init(source: CaptureResult, sourceRect: CGRect) {
        self.source = source
        self.sourceRect = sourceRect
    }

    public func capture() async throws -> CaptureResult {
        let pixelRect = Self.pixelCropRect(
            pointRect: sourceRect,
            scale: source.scale,
            imagePixelSize: source.pixelSize
        )
        guard !pixelRect.isEmpty, let cropped = source.image.cropping(to: pixelRect) else {
            throw CaptureError.invalidCropRect
        }
        return CaptureResult(
            image: cropped,
            scale: source.scale,
            displayID: source.displayID,
            kind: .area
        )
    }

    /// Points → pixels at the backdrop's scale, snapped to whole pixels and
    /// clamped to the image bounds. Empty when the selection misses the
    /// image entirely.
    public static func pixelCropRect(
        pointRect: CGRect, scale: CGFloat, imagePixelSize: CGSize
    ) -> CGRect {
        let scaled = CGRect(
            x: (pointRect.origin.x * scale).rounded(),
            y: (pointRect.origin.y * scale).rounded(),
            width: (pointRect.width * scale).rounded(),
            height: (pointRect.height * scale).rounded()
        )
        let bounds = CGRect(origin: .zero, size: imagePixelSize)
        return scaled.intersection(bounds)
    }
}
