import CoreGraphics

/// Draws TeoShot's window shadow around a shadowless window capture.
/// SCScreenshotManager can composite the system shadow, but only by
/// fitting window+shadow into the requested canvas, downscaling the
/// window itself — so we always capture 1:1 shadowless and add our own:
/// deterministic margins, full pixel fidelity, alpha-transparent surround.
public enum WindowShadow {
    /// Canvas grows by this much on every side, in points.
    public static let marginPoints: CGFloat = 56
    static let blurPoints: CGFloat = 36
    static let offsetPoints = CGSize(width: 0, height: 14) // downward
    static let alpha: CGFloat = 0.38

    /// Returns the capture on an enlarged transparent canvas with a soft
    /// shadow behind it; the window's own pixels are untouched.
    public static func composited(_ result: CaptureResult) -> CaptureResult {
        let margin = Int(marginPoints * result.scale)
        let width = result.image.width + margin * 2
        let height = result.image.height + margin * 2
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: result.image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return result
        }
        context.setShadow(
            // CG origin is bottom-left: negative y casts the shadow downward.
            offset: CGSize(width: 0, height: -offsetPoints.height * result.scale),
            blur: blurPoints * result.scale,
            color: CGColor(gray: 0, alpha: alpha)
        )
        context.draw(
            result.image,
            in: CGRect(
                x: margin, y: margin,
                width: result.image.width, height: result.image.height
            )
        )
        guard let image = context.makeImage() else { return result }
        return CaptureResult(
            image: image,
            scale: result.scale,
            displayID: result.displayID,
            capturedAt: result.capturedAt,
            kind: result.kind
        )
    }
}
