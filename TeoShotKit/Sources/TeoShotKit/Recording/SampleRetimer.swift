import CoreMedia

/// Pure pause/resume timeline math: maps source presentation timestamps
/// onto a gapless output timeline. Works on CMTime directly so the same
/// retimer serves video and audio at any timescale.
public struct SampleRetimer: Sendable {
    private var pausedTotal: CMTime = .zero
    private var pauseStartedAt: CMTime?

    public init() {}

    public var isPaused: Bool { pauseStartedAt != nil }

    /// Marks the pause boundary. Redundant pauses are ignored.
    public mutating func pause(at time: CMTime) {
        guard pauseStartedAt == nil else { return }
        pauseStartedAt = time
    }

    /// Closes the pause gap exactly: everything after resume is shifted
    /// back by the accumulated paused duration.
    public mutating func resume(at time: CMTime) {
        guard let pauseStartedAt else { return }
        pausedTotal = CMTimeAdd(pausedTotal, CMTimeSubtract(time, pauseStartedAt))
        self.pauseStartedAt = nil
    }

    /// Output timestamp for a source timestamp, or nil while paused
    /// (the sample must be dropped).
    public mutating func retimed(_ time: CMTime) -> CMTime? {
        guard pauseStartedAt == nil else { return nil }
        return CMTimeSubtract(time, pausedTotal)
    }

    /// Where `time` falls on the output timeline, without consuming it:
    /// frozen at the pause boundary while paused. This is what elapsed
    /// displays read, so the timer and the file share one timeline.
    public func outputPosition(for time: CMTime) -> CMTime {
        if let pauseStartedAt {
            return CMTimeSubtract(pauseStartedAt, pausedTotal)
        }
        return CMTimeSubtract(time, pausedTotal)
    }
}
