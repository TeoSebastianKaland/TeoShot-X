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
        thumbnailSource: CGImage? = nil,
        fullImage: CaptureResult? = nil
    ) -> UUID {
        store.record(
            kind: kind,
            capturedAt: date,
            pixelWidth: 800,
            pixelHeight: 600,
            duration: duration,
            thumbnailSource: thumbnailSource,
            fullImage: fullImage,
            now: date
        )
    }

    private func solidImage(width: Int = 64, height: Int = 64) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func stillResult(at date: Date, width: Int = 64, height: Int = 64) -> CaptureResult {
        CaptureResult(
            image: solidImage(width: width, height: height),
            scale: 2, capturedAt: date, kind: .area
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

    @Test func aPinSentBackToTheStackIsTheSameRecordPendingAgain() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        let id = insert(store, at: Self.t0)

        store.updateDisposition(id: id, .pinned)
        store.updateDisposition(id: id, .pending)
        #expect(store.records().map(\.recordID) == [id])
        #expect(store.records().first?.disposition == .pending)

        store.updateDisposition(id: id, .copied)
        #expect(store.records().first?.disposition == .copied)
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

    // MARK: - Full-image storage (editable history)

    @Test func fullImageLandsOnDiskAfterDeliveryAlreadyReturned() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try CaptureHistoryStore(inMemory: true, imagesDirectory: dir)
        let result = stillResult(at: Self.t0)

        let id = insert(store, at: Self.t0, thumbnailSource: result.image, fullImage: result)

        // record() already returned with the record inserted — delivery is
        // never delayed by the encode. The detached write can't have landed
        // yet: its completion needs the main actor, which this test holds.
        #expect(store.records().count == 1)
        #expect(store.records().first?.fullImageBytes == nil)

        await store.waitForPendingFullImageWrites()

        let record = try #require(store.records().first)
        let bytes = try #require(record.fullImageBytes)
        let url = store.fullImageURL(for: id)
        #expect(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == bytes)

        // The file is a lossless master: PNG at native pixels with the true
        // DPI embedded (144 at 2x — what slice 2's scale recovery reads).
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try #require(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
        #expect(props[kCGImagePropertyPixelWidth] as? Int == 64)
        #expect(props[kCGImagePropertyPixelHeight] as? Int == 64)
        #expect(props[kCGImagePropertyDPIWidth] as? Double == 144)
    }

    @Test func diskUsageMeasuresActualBytesAndSurvivesBudgetShrink() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try CaptureHistoryStore(inMemory: true, imagesDirectory: dir)
        #expect(store.measureFullImageDiskUsageBytes() == 0)

        insert(store, at: Self.t0, fullImage: stillResult(at: Self.t0))
        await store.waitForPendingFullImageWrites()

        // The readout is the real directory total — and nonisolated, so it
        // can run off the main actor (what the settings tab does).
        let recorded = try #require(store.records().first?.fullImageBytes)
        let measured = await Task.detached { store.measureFullImageDiskUsageBytes() }.value
        #expect(measured == recorded)

        // Shrinking the budget below usage evicts the image file but must
        // not touch the record itself. Prune clock pinned to t0 so the
        // time pass is inert — this asserts the budget pass alone.
        store.fullImageBudgetBytes = 0
        store.pruneExpired(now: Self.t0)
        #expect(store.records().count == 1)
        #expect(store.records().first?.fullImageBytes == nil)
        #expect(store.measureFullImageDiskUsageBytes() == 0)
    }

    @Test func recordingsNeverStoreAFullImage() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try CaptureHistoryStore(inMemory: true, imagesDirectory: dir)

        let id = insert(
            store, kind: .recording, at: Self.t0, duration: 2,
            fullImage: stillResult(at: Self.t0)
        )
        await store.waitForPendingFullImageWrites()

        #expect(store.records().first?.fullImageBytes == nil)
        #expect(!FileManager.default.fileExists(atPath: store.fullImageURL(for: id).path))
    }

    @Test func savedResolutionDeletesTheHistoryOwnedCopy() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let userFile = dir.appendingPathComponent("Users Shot.png")
        try Data("user's pixels".utf8).write(to: userFile)

        let store = try CaptureHistoryStore(inMemory: true, imagesDirectory: dir)
        let id = insert(store, at: Self.t0, fullImage: stillResult(at: Self.t0))
        await store.waitForPendingFullImageWrites()
        #expect(store.records().first?.fullImageBytes != nil)

        store.updateDisposition(id: id, .saved(userFile))

        // The user's file is the master now; the history copy is gone.
        #expect(store.records().first?.fullImageBytes == nil)
        #expect(!FileManager.default.fileExists(atPath: store.fullImageURL(for: id).path))
        #expect(FileManager.default.fileExists(atPath: userFile.path))
    }

    @Test func savedResolutionBeatsAPendingWrite() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let userFile = dir.appendingPathComponent("Users Shot.png")
        try Data("user's pixels".utf8).write(to: userFile)

        let store = try CaptureHistoryStore(inMemory: true, imagesDirectory: dir)
        let id = insert(store, at: Self.t0, fullImage: stillResult(at: Self.t0))
        // Resolve .saved while the detached write is still in flight: the
        // completion must notice and discard its own file.
        store.updateDisposition(id: id, .saved(userFile))
        await store.waitForPendingFullImageWrites()

        #expect(store.records().first?.fullImageBytes == nil)
        #expect(!FileManager.default.fileExists(atPath: store.fullImageURL(for: id).path))
        #expect(FileManager.default.fileExists(atPath: userFile.path))
    }

    @Test func timePruneDeletesHistoryImagesButNeverUserFiles() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let userFile = dir.appendingPathComponent("Kept Shot.png")
        try Data("user's pixels".utf8).write(to: userFile)

        let store = try CaptureHistoryStore(inMemory: true, imagesDirectory: dir)
        store.retention = .oneDay
        let unsaved = insert(store, at: Self.t0, fullImage: stillResult(at: Self.t0))
        let saved = insert(store, at: Self.t0)
        store.updateDisposition(id: saved, .saved(userFile))
        await store.waitForPendingFullImageWrites()
        #expect(FileManager.default.fileExists(atPath: store.fullImageURL(for: unsaved).path))

        store.pruneExpired(now: Self.t0.addingTimeInterval(3 * 86_400))

        #expect(store.records().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.fullImageURL(for: unsaved).path))
        #expect(FileManager.default.fileExists(atPath: userFile.path))
    }

    @Test func budgetEvictionDropsOldestToRevealOnlyKeepingRecordAndThumbnail() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try CaptureHistoryStore(inMemory: true, imagesDirectory: dir)

        var ids: [UUID] = []
        for offset in [0.0, 60, 120] {
            let date = Self.t0.addingTimeInterval(offset)
            let result = stillResult(at: date)
            ids.append(insert(store, at: date, thumbnailSource: result.image, fullImage: result))
        }
        await store.waitForPendingFullImageWrites()

        // Newest-first records; budget fits exactly the two newest images.
        let sizes = store.records().map { $0.fullImageBytes ?? 0 }
        #expect(sizes.allSatisfy { $0 > 0 })
        store.fullImageBudgetBytes = sizes[0] + sizes[1]

        store.pruneExpired(now: Self.t0.addingTimeInterval(180))

        let records = store.records()
        #expect(records.count == 3)
        let oldest = try #require(records.first { $0.recordID == ids[0] })
        #expect(oldest.fullImageBytes == nil)
        #expect(oldest.thumbnail != nil)
        #expect(!FileManager.default.fileExists(atPath: store.fullImageURL(for: ids[0]).path))
        for kept in ids[1...] {
            #expect(records.first { $0.recordID == kept }?.fullImageBytes != nil)
            #expect(FileManager.default.fileExists(atPath: store.fullImageURL(for: kept).path))
        }
    }

    @Test func retentionOffStillEnforcesTheBudgetAndPostsOnce() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try CaptureHistoryStore(inMemory: true, imagesDirectory: dir)
        store.retention = .off
        let old = insert(store, at: Self.t0, fullImage: stillResult(at: Self.t0))
        insert(
            store, at: Self.t0.addingTimeInterval(60),
            fullImage: stillResult(at: Self.t0.addingTimeInterval(60))
        )
        await store.waitForPendingFullImageWrites()

        let sizes = store.records().map { $0.fullImageBytes ?? 0 }
        store.fullImageBudgetBytes = sizes[0]

        final class Counter: @unchecked Sendable { var value = 0 }
        let count = Counter()
        let token = NotificationCenter.default.addObserver(
            forName: CaptureHistoryStore.didChangeNotification, object: store, queue: nil
        ) { _ in count.value += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        store.pruneExpired(now: Self.t0.addingTimeInterval(120))
        #expect(store.records().count == 2)
        #expect(store.records().first { $0.recordID == old }?.fullImageBytes == nil)
        #expect(count.value == 1)

        // Back under budget: the next prune is a silent no-op.
        store.pruneExpired(now: Self.t0.addingTimeInterval(180))
        #expect(count.value == 1)
    }

    @Test func deleteRemovesTheHistoryImageFile() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try CaptureHistoryStore(inMemory: true, imagesDirectory: dir)
        let id = insert(store, at: Self.t0, fullImage: stillResult(at: Self.t0))
        await store.waitForPendingFullImageWrites()
        #expect(FileManager.default.fileExists(atPath: store.fullImageURL(for: id).path))

        store.delete(id: id)

        #expect(store.records().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.fullImageURL(for: id).path))
    }

    @Test func orphanSweepRemovesOnlyUnreferencedFiles() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try CaptureHistoryStore(inMemory: true, imagesDirectory: dir)
        let live = insert(store, at: Self.t0, fullImage: stillResult(at: Self.t0))
        await store.waitForPendingFullImageWrites()

        let orphan = dir.appendingPathComponent("\(UUID().uuidString).png")
        try Data("stale pixels".utf8).write(to: orphan)
        let junk = dir.appendingPathComponent("not-a-record.txt")
        try Data("junk".utf8).write(to: junk)

        store.sweepOrphanedImages()

        #expect(FileManager.default.fileExists(atPath: store.fullImageURL(for: live).path))
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(!FileManager.default.fileExists(atPath: junk.path))
    }

    @Test func failedWriteDegradesToThumbnailOnlyWithoutBlockingDelivery() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        // The images "directory" is an existing FILE: every write attempt
        // fails at createDirectory. Delivery must not care.
        let blocked = dir.appendingPathComponent("blocked")
        try Data().write(to: blocked)

        let store = try CaptureHistoryStore(inMemory: true, imagesDirectory: blocked)
        let result = stillResult(at: Self.t0)
        insert(store, at: Self.t0, thumbnailSource: result.image, fullImage: result)
        await store.waitForPendingFullImageWrites()

        // A valid thumbnail-only record — no corruption, nothing on disk.
        let record = try #require(store.records().first)
        #expect(record.fullImageBytes == nil)
        #expect(record.thumbnail != nil)
        #expect(record.disposition == .pending)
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
