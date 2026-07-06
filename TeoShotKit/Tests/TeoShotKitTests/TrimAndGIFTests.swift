import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import Testing
@testable import TeoShotKit

// MARK: - Trim math (pure)

struct TrimSelectionTests {
    @Test func fullRangeDetection() {
        let selection = TrimSelection.fullRange(duration: 10)
        #expect(selection.isFullRange(duration: 10))
        #expect(!TrimSelection(start: 1, end: 10).isFullRange(duration: 10))
        #expect(TrimSelection(start: 0.02, end: 9.98).isFullRange(duration: 10),
                "sub-tolerance nudges still count as full range")
    }

    @Test func clampKeepsSelectionInsideAsset() {
        let clamped = TrimSelection(start: -2, end: 14)
            .clamped(duration: 10, movingStart: false)
        #expect(clamped == TrimSelection(start: 0, end: 10))
    }

    @Test func minimumLengthAnchorsOnTheStationaryHandle() {
        // Dragging the start handle into the end: start gives way.
        let fromStart = TrimSelection(start: 7.9, end: 8)
            .clamped(duration: 10, minimumLength: 0.5, movingStart: true)
        #expect(fromStart == TrimSelection(start: 7.5, end: 8))

        // Dragging the end handle into the start: end gives way.
        let fromEnd = TrimSelection(start: 2, end: 2.1)
            .clamped(duration: 10, minimumLength: 0.5, movingStart: false)
        #expect(fromEnd == TrimSelection(start: 2, end: 2.5))
    }

    @Test func shortAssetShrinksTheMinimum() {
        let clamped = TrimSelection(start: 0, end: 0.3)
            .clamped(duration: 0.3, minimumLength: 0.5, movingStart: false)
        #expect(clamped == TrimSelection(start: 0, end: 0.3))
    }
}

// MARK: - Movie fixture

/// One 3s 30fps movie shared by the trim/GIF tests — session-produced, so
/// it exercises the same writer output the app trims and exports.
@MainActor
func makeTestMovie(seconds: Double = 3.0) async throws -> URL {
    let source = FakeFrameSource()
    let clockBox = ClockBox()
    let session = RecordingSession(source: source, now: { clockBox.now })
    try await session.start()
    let frames = Int(seconds * 30)
    for index in 0..<frames {
        source.push(makeVideoFrame(index: index, at: Double(index) / 30))
    }
    clockBox.now = CMTime(seconds: seconds, preferredTimescale: 600)
    return try await session.stop().url
}

// MARK: - VideoTrimmer

@MainActor
struct VideoTrimmerTests {
    @Test func trimProducesAPlayableMovieOfTheRequestedLength() async throws {
        let movie = try await makeTestMovie()
        defer { try? FileManager.default.removeItem(at: movie) }

        let trimmed = try await VideoTrimmer.trim(movieAt: movie, to: 0.5...2.0)
        defer { try? FileManager.default.removeItem(at: trimmed) }

        let asset = AVURLAsset(url: trimmed)
        let duration = CMTimeGetSeconds(try await asset.load(.duration))
        // Passthrough cuts on sample boundaries; a frame of slack is fair.
        #expect(abs(duration - 1.5) < 0.1)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        #expect(try await tracks.first?.load(.isPlayable) == true)
    }
}

// MARK: - GIFExporter

@MainActor
struct GIFExporterTests {
    private func gifURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("GIFExporterTests-\(UUID().uuidString).gif")
    }

    @Test func exportsLoopingGIFAtTheSampledRate() async throws {
        let movie = try await makeTestMovie()
        defer { try? FileManager.default.removeItem(at: movie) }
        let gif = gifURL()
        defer { try? FileManager.default.removeItem(at: gif) }

        let summary = try await GIFExporter.export(
            movieAt: movie,
            settings: GIFExportSettings(framesPerSecond: 10, maxWidth: 640),
            to: gif
        )

        // 3s at 10fps → ~30 frames.
        #expect(abs(summary.frameCount - 30) <= 2)
        #expect(summary.byteCount > 0)

        let source = try #require(CGImageSourceCreateWithURL(gif as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == summary.frameCount)

        // Loops forever: LoopCount 0 in the GIF container properties.
        let props = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gifDict = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        #expect(gifDict?[kCGImagePropertyGIFLoopCount] as? Int == 0)

        // Per-frame delay ≈ 1/fps.
        let frameProps = CGImageSourceCopyPropertiesAtIndex(source, 1, nil) as? [CFString: Any]
        let frameGIF = frameProps?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let delay = frameGIF?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
        #expect(delay != nil && abs(delay! - 0.1) < 0.02)
    }

    @Test func honorsTheTrimRange() async throws {
        let movie = try await makeTestMovie()
        defer { try? FileManager.default.removeItem(at: movie) }
        let gif = gifURL()
        defer { try? FileManager.default.removeItem(at: gif) }

        let summary = try await GIFExporter.export(
            movieAt: movie,
            timeRange: 1.0...2.0,
            settings: GIFExportSettings(framesPerSecond: 10, maxWidth: 640),
            to: gif
        )

        // 1s of a 3s movie at 10fps → ~10 frames, not ~30.
        #expect(abs(summary.frameCount - 10) <= 2)
    }

    @Test func capsOutputWidth() async throws {
        // Source frames are 320 wide; cap at 200 → scaled, aspect kept.
        let movie = try await makeTestMovie(seconds: 1)
        defer { try? FileManager.default.removeItem(at: movie) }
        let gif = gifURL()
        defer { try? FileManager.default.removeItem(at: gif) }

        let summary = try await GIFExporter.export(
            movieAt: movie,
            settings: GIFExportSettings(framesPerSecond: 10, maxWidth: 200),
            to: gif
        )

        #expect(summary.pixelSize.width == 200)
        #expect(abs(summary.pixelSize.height - 125) <= 1) // 320×200 → 200×125

        let source = try #require(CGImageSourceCreateWithURL(gif as CFURL, nil))
        let frame = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(frame.width == 200)
    }

    @Test func widthUnderTheCapIsNotUpscaled() async throws {
        let movie = try await makeTestMovie(seconds: 1)
        defer { try? FileManager.default.removeItem(at: movie) }
        let gif = gifURL()
        defer { try? FileManager.default.removeItem(at: gif) }

        let summary = try await GIFExporter.export(
            movieAt: movie,
            settings: GIFExportSettings(framesPerSecond: 10, maxWidth: 640),
            to: gif
        )
        #expect(summary.pixelSize.width == 320, "smaller sources stay at native size")
    }
}
