import AVFoundation
import CoreGraphics
import Foundation

/// Poster frame + duration for a recorded movie, read straight from the
/// file. What the Quick Access video card shows; all AVFoundation contact
/// stays in the kit.
public enum VideoThumbnailer {
    /// CGImage is immutable, so cross-actor transfer is safe.
    public struct Poster: @unchecked Sendable {
        public let firstFrame: CGImage
        public let duration: TimeInterval
    }

    public static func poster(for url: URL) async throws -> Poster {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        // Exact-first-frame before, half a second of slack after: never a
        // frame from later material, but tolerant of keyframe placement.
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        let (image, _) = try await generator.image(at: .zero)
        return Poster(firstFrame: image, duration: CMTimeGetSeconds(duration))
    }
}
