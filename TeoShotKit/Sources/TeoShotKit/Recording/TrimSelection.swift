import Foundation

/// Pure trim-range math for the trim UI: a start/end pair in seconds that
/// can be clamped against an asset's duration and a minimum length, so
/// handle-drag logic stays testable without AVFoundation.
public struct TrimSelection: Equatable, Sendable {
    public var start: TimeInterval
    public var end: TimeInterval

    public init(start: TimeInterval, end: TimeInterval) {
        self.start = start
        self.end = end
    }

    public static func fullRange(duration: TimeInterval) -> TrimSelection {
        TrimSelection(start: 0, end: duration)
    }

    public var length: TimeInterval { max(0, end - start) }

    public var range: ClosedRange<TimeInterval> { min(start, end)...max(start, end) }

    /// True when the selection is effectively the whole asset — saving can
    /// then move the file instead of re-exporting it.
    public func isFullRange(duration: TimeInterval, tolerance: TimeInterval = 0.05) -> Bool {
        start <= tolerance && end >= duration - tolerance
    }

    /// Keeps the selection inside [0, duration] and at least
    /// `minimumLength` long, anchoring on the handle the user is NOT
    /// moving: `movingStart` tells which edge gives way.
    public func clamped(
        duration: TimeInterval,
        minimumLength: TimeInterval = 0.5,
        movingStart: Bool
    ) -> TrimSelection {
        var s = min(max(start, 0), duration)
        var e = min(max(end, 0), duration)
        let minLen = min(minimumLength, duration)
        if e - s < minLen {
            if movingStart {
                s = max(0, e - minLen)
                if e - s < minLen { e = min(duration, s + minLen) }
            } else {
                e = min(duration, s + minLen)
                if e - s < minLen { s = max(0, e - minLen) }
            }
        }
        return TrimSelection(start: s, end: e)
    }
}
