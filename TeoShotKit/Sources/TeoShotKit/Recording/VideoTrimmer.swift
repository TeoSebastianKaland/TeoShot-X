import AVFoundation
import Foundation

public enum TrimError: Error, Equatable, Sendable {
    case exportSetupFailed
    case exportFailed
}

/// Cuts a movie down to a time range WITHOUT re-encoding: a passthrough
/// AVAssetExportSession rewrites container edits only, so trimming a
/// minutes-long recording takes moments and loses no quality.
public enum VideoTrimmer {
    public static func trim(
        movieAt url: URL,
        to range: ClosedRange<TimeInterval>,
        outputDirectory: URL = FileManager.default.temporaryDirectory
    ) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(
            asset: asset, presetName: AVAssetExportPresetPassthrough
        ) else {
            throw TrimError.exportSetupFailed
        }
        let output = outputDirectory
            .appendingPathComponent("TeoShotTrim-\(UUID().uuidString)")
            .appendingPathExtension("mp4")
        session.timeRange = CMTimeRange(
            start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
            end: CMTime(seconds: range.upperBound, preferredTimescale: 600)
        )
        do {
            try await session.export(to: output, as: .mp4)
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw TrimError.exportFailed
        }
        return output
    }
}
