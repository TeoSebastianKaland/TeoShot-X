import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import TeoShotKit

@MainActor
struct CaptureHistoryStoreTests {
    /// Fixed epoch so every prune decision is deterministic — no wall clock
    /// anywhere in these tests.
    private static let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    private func insert(
        _ store: CaptureHistoryStore,
        kind: HistoryItemKind = .area,
        at date: Date,
        duration: TimeInterval? = nil,
        thumbnailSource: CGImage? = nil
    ) -> UUID {
        store.record(
            kind: kind,
            capturedAt: date,
            pixelWidth: 800,
            pixelHeight: 600,
            duration: duration,
            thumbnailSource: thumbnailSource,
            now: date
        )
    }

    // MARK: - Insert / query

    @Test func recordsComeBackNewestFirstWithFieldsIntact() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        let oldest = insert(store, kind: .area, at: Self.t0)
        let middle = insert(store, kind: .window, at: Self.t0.addingTimeInterval(60))
        let newest = insert(
            store, kind: .recording, at: Self.t0.addingTimeInterval(120), duration: 3.5
        )

        let all = store.records()
        #expect(all.map(\.recordID) == [newest, middle, oldest])

        let recording = all[0]
        #expect(recording.kind == .recording)
        #expect(recording.capturedAt == Self.t0.addingTimeInterval(120))
        #expect(recording.pixelWidth == 800)
        #expect(recording.pixelHeight == 600)
        #expect(recording.duration == 3.5)
        #expect(all[1].duration == nil)
    }

    @Test func stillsAndRecordingsFilterSplitTheLedger() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        insert(store, kind: .area, at: Self.t0)
        insert(store, kind: .recording, at: Self.t0.addingTimeInterval(1), duration: 2)
        insert(store, kind: .scrolling, at: Self.t0.addingTimeInterval(2))
        insert(store, kind: .fullscreen, at: Self.t0.addingTimeInterval(3))

        let stills = store.records(stillsOnly: true)
        #expect(stills.count == 3)
        #expect(stills.allSatisfy { $0.kind.isStill })

        let recordings = store.records(stillsOnly: false)
        #expect(recordings.map(\.kind) == [.recording])

        #expect(store.records().count == 4)
    }

    @Test func deleteSparesTheUsersSavedFile() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let savedFile = dir.appendingPathComponent("Kept Shot.png")
        try Data("user's pixels".utf8).write(to: savedFile)

        let store = try CaptureHistoryStore(inMemory: true)
        let id = insert(store, at: Self.t0)
        store.updateDisposition(id: id, .saved(savedFile))

        store.delete(id: id)

        #expect(store.records().isEmpty)
        #expect(FileManager.default.fileExists(atPath: savedFile.path))
    }

    @Test func deleteRemovesOnlyTheTargetedRecord() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        let doomed = insert(store, at: Self.t0)
        let kept = insert(store, at: Self.t0.addingTimeInterval(1))

        store.delete(id: doomed)

        #expect(store.records().map(\.recordID) == [kept])
    }

    // MARK: - Disposition

    @Test func dispositionStartsPendingAndFollowsTheCardsResolution() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        let id = insert(store, at: Self.t0)
        #expect(store.records().first?.disposition == .pending)

        store.updateDisposition(id: id, .copied)
        #expect(store.records().first?.disposition == .copied)

        store.updateDisposition(id: id, .pinned)
        #expect(store.records().first?.disposition == .pinned)

        store.updateDisposition(id: id, .annotated)
        #expect(store.records().first?.disposition == .annotated)

        store.updateDisposition(id: id, .dismissed)
        #expect(store.records().first?.disposition == .dismissed)
    }

    @Test func savedDispositionRoundTripsItsURL() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        let id = insert(store, at: Self.t0)
        let savedURL = URL(fileURLWithPath: "/Users/teo/Desktop/TeoShot 2026-07-08.png")

        store.updateDisposition(id: id, .saved(savedURL))

        // Read back through a fresh fetch, not the in-hand object.
        let record = try #require(store.records().first)
        #expect(record.disposition == .saved(savedURL))
        #expect(record.savedPath == savedURL.path)

        // Un-saving clears the path rather than leaving it stale.
        store.updateDisposition(id: id, .pending)
        let reverted = try #require(store.records().first)
        #expect(reverted.disposition == .pending)
        #expect(reverted.savedPath == nil)
    }

    // MARK: - Retention pruning

    @Test func insertTriggerPrunesExpiredRecords() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        store.retention = .oneDay
        let stale = insert(store, at: Self.t0)
        let fresh = store.record(
            kind: .window,
            capturedAt: Self.t0.addingTimeInterval(2 * 86_400),
            pixelWidth: 800,
            pixelHeight: 600,
            now: Self.t0.addingTimeInterval(2 * 86_400)
        )

        let survivors = store.records()
        #expect(survivors.map(\.recordID) == [fresh])
        #expect(!survivors.contains { $0.recordID == stale })
    }

    @Test func launchTriggerPrunesOnlyRecordsPastTheWindow() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        store.retention = .oneWeek
        let expired = insert(store, at: Self.t0)
        let inside = insert(store, at: Self.t0.addingTimeInterval(5 * 86_400))

        store.pruneExpired(now: Self.t0.addingTimeInterval(8 * 86_400))

        let survivors = store.records()
        #expect(survivors.map(\.recordID) == [inside])
        #expect(!survivors.contains { $0.recordID == expired })
    }

    @Test func retentionOffPrunesNothingEver() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        store.retention = .off
        insert(store, at: Self.t0)

        store.pruneExpired(now: Self.t0.addingTimeInterval(400 * 86_400))
        insert(store, at: Self.t0.addingTimeInterval(400 * 86_400))

        #expect(store.records().count == 2)
    }

    @Test func pruneDeletesTheRecordButNeverTheUsersSavedFile() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let savedFile = dir.appendingPathComponent("Saved Shot.png")
        try Data("user's pixels".utf8).write(to: savedFile)

        let store = try CaptureHistoryStore(inMemory: true)
        store.retention = .oneDay
        let id = insert(store, at: Self.t0)
        store.updateDisposition(id: id, .saved(savedFile))

        store.pruneExpired(now: Self.t0.addingTimeInterval(3 * 86_400))

        #expect(store.records().isEmpty)
        #expect(FileManager.default.fileExists(atPath: savedFile.path))
    }

    // MARK: - Thumbnail cap

    @Test func thumbnailNeverExceedsTheByteCapNorStoresTheFullBitmap() throws {
        // Text-like noisy content at retina-screenshot size: the worst case
        // for JPEG, and ~7.3MB as a raw bitmap.
        let width = 1600, height = 1200
        let source = ScrollFixture.image(
            from: ScrollFixture.makeTallSource(width: width, height: height),
            width: width, height: height
        )

        let data = try #require(HistoryThumbnail.jpegData(
            from: source, byteCap: CaptureHistoryStore.thumbnailByteCap
        ))
        #expect(data.count <= CaptureHistoryStore.thumbnailByteCap)

        let store = try CaptureHistoryStore(inMemory: true)
        insert(store, at: Self.t0, thumbnailSource: source)
        let stored = try #require(store.records().first?.thumbnail)
        #expect(stored.count <= CaptureHistoryStore.thumbnailByteCap)

        // What's stored is a downscaled preview, not the capture: decode it
        // and check the pixel dimensions collapsed to thumbnail size.
        let decoded = try #require(
            CGImageSourceCreateWithData(stored as CFData, nil).flatMap {
                CGImageSourceCreateImageAtIndex($0, 0, nil)
            }
        )
        #expect(max(decoded.width, decoded.height) <= 320)
        #expect(decoded.width < width && decoded.height < height)
    }

    // MARK: - Relaunch round-trip

    @Test func onDiskStoreSurvivesRelaunch() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("History.store")
        let savedURL = URL(fileURLWithPath: "/Users/teo/Desktop/Kept.png")

        var id: UUID?
        do {
            let store = try CaptureHistoryStore(url: storeURL)
            id = insert(store, kind: .window, at: Self.t0)
            store.updateDisposition(id: id!, .saved(savedURL))
        } // First "launch" ends; the container deinits.

        // If any save silently failed, this container comes back empty and
        // the count assertion below is the tripwire.
        let reopened = try CaptureHistoryStore(url: storeURL)
        let all = reopened.records()
        #expect(all.count == 1)

        let record = try #require(all.first)
        #expect(record.recordID == id)
        #expect(record.kind == .window)
        #expect(record.capturedAt == Self.t0)
        #expect(record.pixelWidth == 800)
        #expect(record.pixelHeight == 600)
        #expect(record.disposition == .saved(savedURL))
    }
}
