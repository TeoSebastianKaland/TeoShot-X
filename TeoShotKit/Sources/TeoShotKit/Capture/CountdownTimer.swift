import Foundation
import Observation

/// Self-timer countdown: observable remaining-seconds for the HUD, an
/// awaitable outcome for the capture flow, and an injectable sleeper so
/// tests drive the sequence without real time.
@Observable @MainActor
public final class CountdownTimer {
    public enum Phase: Equatable, Sendable {
        case idle, running, fired, cancelled
    }

    public private(set) var phase: Phase = .idle
    public private(set) var remaining: Int

    private let sleeper: @Sendable (_ seconds: Double) async throws -> Void
    private var runTask: Task<Bool, Never>?

    public init(
        seconds: Int,
        sleeper: @escaping @Sendable (_ seconds: Double) async throws -> Void = {
            try await Task.sleep(for: .seconds($0))
        }
    ) {
        remaining = max(1, seconds)
        self.sleeper = sleeper
    }

    /// Counts down to zero. Returns true when the timer fired, false when
    /// cancel() interrupted it. Runs once; repeat calls return the outcome
    /// of the first run.
    public func run() async -> Bool {
        if let runTask { return await runTask.value }
        phase = .running
        let task = Task { [sleeper] in
            while remaining > 0 {
                do {
                    try await sleeper(1)
                } catch {
                    phase = .cancelled
                    return false
                }
                guard phase == .running else { return false }
                remaining -= 1
            }
            phase = .fired
            return true
        }
        runTask = task
        return await task.value
    }

    /// Stops a running countdown; run() then resolves false. Idempotent,
    /// no effect after firing.
    public func cancel() {
        guard phase == .running else { return }
        phase = .cancelled
        runTask?.cancel()
    }
}
