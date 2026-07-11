import Foundation
import Testing
@testable import TeoShotKit

/// The store's didChange contract: posts after every mutation that changed
/// the ledger, stays silent on no-ops. Live UI (the History window) hangs
/// off this signal, so a phantom post means flicker-refreshes and a missed
/// one means a stale window.
@MainActor
struct HistoryChangeNotificationTests {
    private static let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    /// Counts didChange posts from exactly this store instance for the
    /// lifetime of the returned token.
    private func countPosts(from store: CaptureHistoryStore, into count: Counter) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: CaptureHistoryStore.didChangeNotification,
            object: store,
            queue: nil
        ) { _ in count.value += 1 }
    }

    private final class Counter: @unchecked Sendable {
        var value = 0
    }

    @Test func recordPosts() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        let count = Counter()
        let token = countPosts(from: store, into: count)
        defer { NotificationCenter.default.removeObserver(token) }

        store.record(kind: .area, capturedAt: Self.t0, pixelWidth: 8, pixelHeight: 6, now: Self.t0)
        #expect(count.value == 1)
    }

    @Test func updateDispositionPostsOnlyWhenTheRecordExists() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        let id = store.record(
            kind: .area, capturedAt: Self.t0, pixelWidth: 8, pixelHeight: 6, now: Self.t0
        )
        let count = Counter()
        let token = countPosts(from: store, into: count)
        defer { NotificationCenter.default.removeObserver(token) }

        store.updateDisposition(id: id, .copied)
        #expect(count.value == 1)

        store.updateDisposition(id: UUID(), .dismissed)
        #expect(count.value == 1)
    }

    @Test func deletePostsOnlyWhenTheRecordExists() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        let id = store.record(
            kind: .area, capturedAt: Self.t0, pixelWidth: 8, pixelHeight: 6, now: Self.t0
        )
        let count = Counter()
        let token = countPosts(from: store, into: count)
        defer { NotificationCenter.default.removeObserver(token) }

        store.delete(id: id)
        #expect(count.value == 1)

        store.delete(id: id)
        #expect(count.value == 1)
    }

    @Test func prunePostsOnlyWhenSomethingExpired() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        store.retention = .oneDay
        store.record(kind: .area, capturedAt: Self.t0, pixelWidth: 8, pixelHeight: 6, now: Self.t0)
        let count = Counter()
        let token = countPosts(from: store, into: count)
        defer { NotificationCenter.default.removeObserver(token) }

        // Nothing expired yet: silent.
        store.pruneExpired(now: Self.t0.addingTimeInterval(3600))
        #expect(count.value == 0)

        // Past retention: the delete posts.
        store.pruneExpired(now: Self.t0.addingTimeInterval(2 * 86_400))
        #expect(count.value == 1)

        // Ledger already empty: silent again.
        store.pruneExpired(now: Self.t0.addingTimeInterval(3 * 86_400))
        #expect(count.value == 1)
    }

    @Test func pruneWithRetentionOffStaysSilent() throws {
        let store = try CaptureHistoryStore(inMemory: true)
        store.retention = .off
        store.record(kind: .area, capturedAt: Self.t0, pixelWidth: 8, pixelHeight: 6, now: Self.t0)
        let count = Counter()
        let token = countPosts(from: store, into: count)
        defer { NotificationCenter.default.removeObserver(token) }

        store.pruneExpired(now: Self.t0.addingTimeInterval(365 * 86_400))
        #expect(count.value == 0)
    }

    @Test func insertOfAnOldStorePostsPruneAndInsertSeparately() throws {
        // A record() that also prunes fires twice — the window controller's
        // run-loop coalescing depends on both arriving in the same cycle.
        let store = try CaptureHistoryStore(inMemory: true)
        store.retention = .oneDay
        store.record(kind: .area, capturedAt: Self.t0, pixelWidth: 8, pixelHeight: 6, now: Self.t0)
        let count = Counter()
        let token = countPosts(from: store, into: count)
        defer { NotificationCenter.default.removeObserver(token) }

        store.record(
            kind: .window,
            capturedAt: Self.t0.addingTimeInterval(2 * 86_400),
            pixelWidth: 8, pixelHeight: 6,
            now: Self.t0.addingTimeInterval(2 * 86_400)
        )
        #expect(count.value == 2)
    }
}
