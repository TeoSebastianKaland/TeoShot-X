import Foundation
import Testing
@testable import TeoShotKit

struct RecordingSaverTests {
    private let fileManager = FileManager.default

    /// A fake finished recording: known bytes in a temp "session" file.
    private func makeRecording(
        in directory: URL, startedAt: Date, bytes: String = "movie-bytes"
    ) throws -> RecordingResult {
        let url = directory
            .appendingPathComponent("TeoShotRecording-\(UUID().uuidString)")
            .appendingPathExtension("mp4")
        try Data(bytes.utf8).write(to: url)
        return RecordingResult(url: url, duration: 2, frameCount: 60, startedAt: startedAt)
    }

    private func makeSandbox() throws -> URL {
        let url = fileManager.temporaryDirectory
            .appendingPathComponent("RecordingSaverTests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func options(directory: URL, template: String = "Rec %Y-%m-%d at %H.%M.%S") -> SaveOptions {
        SaveOptions(directory: directory, template: template, format: .png, scaling: .native)
    }

    @Test func movesFileToTemplateRenderedDestination() throws {
        let sandbox = try makeSandbox()
        defer { try? fileManager.removeItem(at: sandbox) }
        let destination = sandbox.appendingPathComponent("saves")
        let startedAt = Date(timeIntervalSince1970: 1_750_000_000)
        let recording = try makeRecording(in: sandbox, startedAt: startedAt)

        let saved = try RecordingSaver().save(recording, options: options(directory: destination))

        let expectedBase = FilenameTemplateRenderer.render(
            "Rec %Y-%m-%d at %H.%M.%S", date: startedAt
        )
        #expect(saved.deletingPathExtension().lastPathComponent == expectedBase)
        #expect(saved.deletingLastPathComponent().path == destination.path)
        #expect(try String(contentsOf: saved, encoding: .utf8) == "movie-bytes")
        #expect(!fileManager.fileExists(atPath: recording.url.path),
                "save is a move: the temp file must be gone")
    }

    @Test func extensionComesFromTheRecordingNotTheImageFormat() throws {
        let sandbox = try makeSandbox()
        defer { try? fileManager.removeItem(at: sandbox) }
        let recording = try makeRecording(in: sandbox, startedAt: Date())

        // options.format is .png; a movie must still land as .mp4.
        let saved = try RecordingSaver().save(recording, options: options(directory: sandbox))

        #expect(saved.pathExtension == "mp4")
    }

    @Test func collisionsGetNumericSuffixes() throws {
        let sandbox = try makeSandbox()
        defer { try? fileManager.removeItem(at: sandbox) }
        let startedAt = Date(timeIntervalSince1970: 1_750_000_000)
        let saver = RecordingSaver()

        let first = try saver.save(
            try makeRecording(in: sandbox, startedAt: startedAt, bytes: "one"),
            options: options(directory: sandbox)
        )
        let second = try saver.save(
            try makeRecording(in: sandbox, startedAt: startedAt, bytes: "two"),
            options: options(directory: sandbox)
        )
        let third = try saver.save(
            try makeRecording(in: sandbox, startedAt: startedAt, bytes: "three"),
            options: options(directory: sandbox)
        )

        let base = first.deletingPathExtension().lastPathComponent
        #expect(second.deletingPathExtension().lastPathComponent == base + " 2")
        #expect(third.deletingPathExtension().lastPathComponent == base + " 3")
        #expect(try String(contentsOf: first, encoding: .utf8) == "one",
                "collisions must never overwrite an existing file")
    }
}
