@preconcurrency import AVFoundation
import CoreGraphics
import Foundation

/// Playback + filmstrip support for the trim UI. The UI layer hosts the
/// player view; asset access stays in the kit.
public enum VideoPreview {
    public static func player(for url: URL) -> AVPlayer {
        AVPlayer(url: url)
    }

    /// Evenly spaced thumbnails across the movie for the trim slider's
    /// filmstrip track. Best-effort: a failed frame is skipped rather than
    /// failing the strip.
    public static func filmstrip(
        movieAt url: URL, count: Int, maxHeight: CGFloat = 40
    ) async -> [CGImage] {
        let asset = AVURLAsset(url: url)
        guard count > 0,
              let duration = try? await asset.load(.duration) else { return [] }
        let seconds = CMTimeGetSeconds(duration)
        guard seconds > 0 else { return [] }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 0, height: maxHeight * 2) // 2x for Retina
        // Filmstrip is a scrubbing aid; nearby frames are fine and fast.
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity

        var images: [CGImage] = []
        for index in 0..<count {
            let time = CMTime(
                seconds: seconds * (Double(index) + 0.5) / Double(count),
                preferredTimescale: 600
            )
            if let (image, _) = try? await generator.image(at: time) {
                images.append(image)
            }
        }
        return images
    }
}
