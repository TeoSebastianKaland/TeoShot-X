import Testing
@testable import TeoShotKit

struct QuickAccessEvictionTests {
    private let cap = 5

    @Test func underCapEvictsNothing() {
        // Four cards + one incoming = 5, exactly at cap.
        #expect(QuickAccessEviction.indicesToEvict(
            evictable: [true, true, true, true], cap: cap
        ).isEmpty)
    }

    @Test func overCapEvictsOldestImage() {
        // Five images + one incoming = 6; drop the oldest to fit.
        #expect(QuickAccessEviction.indicesToEvict(
            evictable: [true, true, true, true, true], cap: cap
        ) == [0])
    }

    @Test func videoAtBottomIsSkippedForNextEvictableImage() {
        // Oldest is a recording (not evictable); the next image goes instead.
        let evictable = [false, true, true, true, true]
        #expect(QuickAccessEviction.indicesToEvict(evictable: evictable, cap: cap) == [1])
    }

    @Test func allVideoNeverEvictsEvenOverCap() {
        // A full stack of recordings: the stack runs past the cap rather
        // than delete un-retakeable work.
        let evictable = [false, false, false, false, false]
        #expect(QuickAccessEviction.indicesToEvict(evictable: evictable, cap: cap).isEmpty)
    }

    @Test func evictsMultipleImagesWhenDeeplyOverCap() {
        // A stack already over cap (e.g. it grew past 5 while videos held
        // slots, then videos were routed away) sheds enough images at once.
        let evictable = [true, true, true, true, true, true, true] // 7 + 1 = 8
        #expect(QuickAccessEviction.indicesToEvict(evictable: evictable, cap: cap) == [0, 1, 2])
    }

    @Test func evictsOnlyImagesLeavingVideosPastCap() {
        // Mixed and over cap: every image is shed, videos remain even though
        // the result still exceeds the cap.
        let evictable = [false, true, false, true, false, true] // 6 + 1 = 7
        #expect(QuickAccessEviction.indicesToEvict(evictable: evictable, cap: cap) == [1, 3])
    }
}
