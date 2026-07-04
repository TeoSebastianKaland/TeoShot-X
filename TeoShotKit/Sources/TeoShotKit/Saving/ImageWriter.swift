import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageWriteError: Error, Equatable, Sendable {
    case destinationUnavailable
    case downscaleFailed
    case encodingFailed
}

/// Encodes a capture to disk, honoring format and retina-scaling settings.
/// Native keeps every pixel and embeds the true DPI (144 at 2x) so viewers
/// open the file at its on-screen point size; downscaled resamples to 1x.
public enum ImageWriter {
    public static func write(
        _ result: CaptureResult,
        scaling: RetinaScaling,
        format: ImageFormat,
        to url: URL
    ) throws {
        var image: CGImage
        let pixelsPerPoint: CGFloat
        switch scaling {
        case .native:
            image = result.image
            pixelsPerPoint = result.scale
        case .downscaled1x:
            image = try downscaledToPoints(result)
            pixelsPerPoint = 1
        }

        // JPEG has no alpha channel; without flattening, transparent
        // regions (e.g. around a window shadow) decode as black.
        if format == .jpeg {
            image = flattenedOntoWhite(image)
        }

        let type: UTType = format == .png ? .png : .jpeg
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, type.identifier as CFString, 1, nil
        ) else {
            throw ImageWriteError.destinationUnavailable
        }

        var properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * pixelsPerPoint,
            kCGImagePropertyDPIHeight: 72 * pixelsPerPoint,
        ]
        if format == .jpeg {
            properties[kCGImageDestinationLossyCompressionQuality] = 0.9
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageWriteError.encodingFailed
        }
    }

    private static func flattenedOntoWhite(_ image: CGImage) -> CGImage {
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }

    private static func downscaledToPoints(_ result: CaptureResult) throws -> CGImage {
        guard result.scale > 1 else { return result.image }
        let size = result.pointSize
        guard let context = CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: result.image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ImageWriteError.downscaleFailed
        }
        context.interpolationQuality = .high
        context.draw(result.image, in: CGRect(origin: .zero, size: size))
        guard let image = context.makeImage() else {
            throw ImageWriteError.downscaleFailed
        }
        return image
    }
}
