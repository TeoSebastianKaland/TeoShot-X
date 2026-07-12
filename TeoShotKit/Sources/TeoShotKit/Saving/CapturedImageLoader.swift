import CoreGraphics
import Foundation
import ImageIO

/// Decodes a capture image file — a user-saved file or a history-owned
/// full-image master — back into pixels + scale, the inverse of
/// ImageWriter. Scale is recovered from the embedded DPI (ImageWriter
/// writes 72 x scale into everything it produces), defaulting to 1 when
/// the file carries none. Editable history rides this to rebuild a
/// CaptureResult without persisting scale anywhere.
public enum CapturedImageLoader {
    public static func load(from url: URL) -> (image: CGImage, scale: CGFloat)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = properties?[kCGImagePropertyDPIWidth] as? Double
        let scale = dpi.map { CGFloat($0) / 72 } ?? 1
        return (image, scale > 0 ? scale : 1)
    }
}
