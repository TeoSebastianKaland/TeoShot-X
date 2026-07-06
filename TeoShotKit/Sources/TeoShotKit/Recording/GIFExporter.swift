import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct GIFExportSettings: Equatable, Sendable {
    /// Sampling cap — GIF is a preview format; 10 fps reads smoothly and
    /// keeps files an order of magnitude smaller than the source rate.
    public var framesPerSecond: Int
    /// Output pixel-width cap; Retina sources are downscaled to fit.
    public var maxWidth: CGFloat

    public init(framesPerSecond: Int = 10, maxWidth: CGFloat = 640) {
        self.framesPerSecond = framesPerSecond
        self.maxWidth = maxWidth
    }
}

public struct GIFExportSummary: Equatable, Sendable {
    public let frameCount: Int
    public let pixelSize: CGSize
    public let byteCount: Int
}

public enum GIFExportError: Error, Equatable, Sendable {
    case unreadableMovie
    case noVideoTrack
    case noFramesInRange
    case encodingFailed
}

/// Movie → looping GIF via CGImageDestination (which quantizes a palette
/// per frame). Sampling walks the movie once with AVAssetReader; static
/// stretches collapse into single frames with longer delays, so a mostly
/// still screen recording costs almost nothing.
public enum GIFExporter {
    public static func export(
        movieAt url: URL,
        timeRange: ClosedRange<TimeInterval>? = nil,
        settings: GIFExportSettings = GIFExportSettings(),
        to destination: URL
    ) async throws -> GIFExportSummary {
        try await Task.detached(priority: .userInitiated) {
            try await exportWork(
                movieAt: url, timeRange: timeRange,
                settings: settings, to: destination
            )
        }.value
    }

    private static func exportWork(
        movieAt url: URL,
        timeRange: ClosedRange<TimeInterval>?,
        settings: GIFExportSettings,
        to destination: URL
    ) async throws -> GIFExportSummary {
        let interval = 1.0 / Double(max(1, settings.framesPerSecond))

        // Pass 1 — timestamps: which source frames become GIF frames, and
        // with what delay. CGImageDestination demands the exact image count
        // up front, so this cannot be fused with the encode pass. The pass
        // DECODES (and discards pixels): the container level can carry
        // trailing artifacts (e.g. an endSession edit sample) the decoder
        // never emits, and the two passes must see the identical frame set.
        let plan = try await samplePlan(movieAt: url, timeRange: timeRange, interval: interval)
        guard !plan.isEmpty else { throw GIFExportError.noFramesInRange }

        guard let gifDestination = CGImageDestinationCreateWithURL(
            destination as CFURL, UTType.gif.identifier as CFString, plan.count, nil
        ) else {
            throw GIFExportError.encodingFailed
        }
        CGImageDestinationSetProperties(gifDestination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0], // loop forever
        ] as CFDictionary)

        // Pass 2 — decode, downscale, append.
        let reader = try await makeReader(movieAt: url, timeRange: timeRange, decode: true)
        let context = CIContext()
        var planIndex = 0
        var pixelSize = CGSize.zero
        while planIndex < plan.count,
              let sample = reader.output.copyNextSampleBuffer() {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let pts = CMTimeGetSeconds(sample.presentationTimeStamp)
            guard abs(pts - plan[planIndex].sourceTime) < interval / 4 else { continue }
            guard let image = downscaled(
                      CIImage(cvPixelBuffer: pixelBuffer),
                      maxWidth: settings.maxWidth, context: context
                  )
            else { throw GIFExportError.encodingFailed }
            pixelSize = CGSize(width: image.width, height: image.height)
            CGImageDestinationAddImage(gifDestination, image, [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFUnclampedDelayTime: plan[planIndex].delay,
                    kCGImagePropertyGIFDelayTime: plan[planIndex].delay,
                ],
            ] as CFDictionary)
            planIndex += 1
        }
        guard planIndex == plan.count, CGImageDestinationFinalize(gifDestination) else {
            try? FileManager.default.removeItem(at: destination)
            throw GIFExportError.encodingFailed
        }

        let byteCount = (try? FileManager.default.attributesOfItem(
            atPath: destination.path
        )[.size] as? Int).flatMap { $0 } ?? 0
        return GIFExportSummary(
            frameCount: plan.count, pixelSize: pixelSize, byteCount: byteCount
        )
    }

    private struct PlannedFrame {
        let sourceTime: TimeInterval
        let delay: TimeInterval
    }

    /// Greedy sampling over the source timestamps: take a frame whenever
    /// the next sample slot has passed; a frame that covers several slots
    /// (static content, sparse SCK delivery) carries their combined delay.
    private static func samplePlan(
        movieAt url: URL,
        timeRange: ClosedRange<TimeInterval>?,
        interval: TimeInterval
    ) async throws -> [PlannedFrame] {
        let reader = try await makeReader(movieAt: url, timeRange: timeRange, decode: true)
        var timestamps: [TimeInterval] = []
        while let sample = reader.output.copyNextSampleBuffer() {
            if CMSampleBufferGetImageBuffer(sample) != nil {
                timestamps.append(CMTimeGetSeconds(sample.presentationTimeStamp))
            }
        }
        timestamps.sort() // decode order can differ from presentation order

        var plan: [PlannedFrame] = []
        var nextSlot = timestamps.first ?? 0
        var pending: TimeInterval?
        for pts in timestamps {
            guard pts >= nextSlot else { continue }
            if let start = pending {
                plan.append(PlannedFrame(sourceTime: start, delay: max(interval, pts - start)))
            }
            pending = pts
            let slotsCovered = max(1, ((pts - nextSlot) / interval).rounded(.down) + 1)
            nextSlot += slotsCovered * interval
        }
        if let start = pending {
            let end = timeRange?.upperBound ?? timestamps.last ?? start
            plan.append(PlannedFrame(sourceTime: start, delay: max(interval, end - start)))
        }
        return plan
    }

    private static func makeReader(
        movieAt url: URL,
        timeRange: ClosedRange<TimeInterval>?,
        decode: Bool
    ) async throws -> (reader: AVAssetReader, output: AVAssetReaderTrackOutput) {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
            throw GIFExportError.noVideoTrack
        }
        guard let reader = try? AVAssetReader(asset: asset) else {
            throw GIFExportError.unreadableMovie
        }
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: decode
                ? [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                : nil
        )
        reader.add(output)
        if let timeRange {
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: timeRange.lowerBound, preferredTimescale: 600),
                end: CMTime(seconds: timeRange.upperBound, preferredTimescale: 600)
            )
        }
        guard reader.startReading() else { throw GIFExportError.unreadableMovie }
        return (reader, output)
    }

    private static func downscaled(
        _ image: CIImage, maxWidth: CGFloat, context: CIContext
    ) -> CGImage? {
        var output = image
        let width = image.extent.width
        if width > maxWidth {
            let scale = maxWidth / width
            output = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        return context.createCGImage(output, from: output.extent)
    }
}
