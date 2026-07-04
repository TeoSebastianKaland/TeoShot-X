import Foundation

/// Overflow policy for the Quick Access stack. Screenshots are retakeable,
/// so the oldest may fall off when the stack passes its cap; a recording's
/// card owns minutes of un-retakeable work and its temp file, so overflow
/// never evicts it — the visible stack simply runs past the cap until the
/// user routes a video card somewhere.
public enum QuickAccessEviction {
    /// Indices (into the pre-append list, oldest first) to remove so that
    /// the stack fits `cap` after one new item is appended. Only items
    /// flagged evictable are candidates, oldest first; if evicting every
    /// candidate still leaves the stack over cap, the rest stay anyway.
    public static func indicesToEvict(evictable: [Bool], cap: Int) -> [Int] {
        var overflow = evictable.count + 1 - cap
        guard overflow > 0 else { return [] }
        var indices: [Int] = []
        for (index, canEvict) in evictable.enumerated() where canEvict {
            indices.append(index)
            overflow -= 1
            if overflow == 0 { break }
        }
        return indices
    }
}
