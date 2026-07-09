import Foundation
import Testing
@testable import TeoShotKit

/// The stream-death callback plumbing (S7). handleStreamStopped stands in
/// for SCK's stream(_:didStopWithError:) so no real SCStream is needed.
struct SCStreamFrameSourceOnStoppedTests {
    private struct StreamDied: Error {}

    /// Thread-safe capture box: onStopped is @Sendable and may fire from
    /// an SCK queue in production.
    private final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var errors: [Error?] = []
        func record(_ error: Error?) {
            lock.lock()
            errors.append(error)
            lock.unlock()
        }
        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return errors.count
        }
        var first: Error? {
            lock.lock()
            defer { lock.unlock() }
            return errors.first ?? nil
        }
    }

    @Test func spontaneousDeathFiresOnStoppedOnceWithTheError() {
        let source = SCStreamFrameSource(target: .display(1))
        let reports = Reports()
        // Set before start and frozen after — the handler contract.
        source.onStopped = { reports.record($0) }

        source.handleStreamStopped(StreamDied())
        #expect(reports.count == 1)
        #expect(reports.first is StreamDied)

        // SCK may repeat itself; the owner must hear about death once.
        source.handleStreamStopped(StreamDied())
        #expect(reports.count == 1)
    }

    @Test func intentionalStopSilencesTheDeathReport() async {
        let source = SCStreamFrameSource(target: .display(1))
        let reports = Reports()
        source.onStopped = { reports.record($0) }

        // The normal path: the owner stops the recording. A delegate
        // callback provoked by our own stopCapture() must not masquerade
        // as spontaneous death.
        await source.stop()
        source.handleStreamStopped(StreamDied())
        #expect(reports.count == 0)
    }

    @Test func noCallbackConfiguredIsSafe() {
        let source = SCStreamFrameSource(target: .display(1))
        source.handleStreamStopped(StreamDied()) // must not crash
        source.handleStreamStopped(nil)
    }
}
