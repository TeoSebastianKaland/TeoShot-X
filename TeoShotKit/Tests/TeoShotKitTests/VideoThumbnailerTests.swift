import CoreMedia
import Foundation
import Testing
@testable import TeoShotKit

@MainActor
struct VideoThumbnailerTests {
    @Test func posterReadsFirstFrameAndDurationFromASessionFile() async throws {
        let source = FakeFrameSource()
        let session = RecordingSession(source: source)
        try await session.start()
        for index in 0..<30 {
            source.push(makeVideoFrame(index: index, at: Double(index) / 30))
        }
        let result = try await session.stop()
        defer { try? FileManager.default.removeItem(at: result.url) }

        let poster = try await VideoThumbnailer.poster(for: result.url)

        #expect(abs(poster.duration - result.duration) < 0.05)
        #expect(poster.firstFrame.width == 320)
        #expect(poster.firstFrame.height == 200)
    }

    @Test func posterFailsCleanlyOnAMissingFile() async {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("VideoThumbnailerTests-missing.mp4")
        await #expect(throws: Error.self) {
            _ = try await VideoThumbnailer.poster(for: missing)
        }
    }
}
