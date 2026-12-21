import CoreGraphics
import Testing
@testable import TeoShotKit

struct QuickAccessLayoutTests {
    private let layout = QuickAccessLayout(
        cardSize: CGSize(width: 240, height: 171),
        cardSpacing: 10, contentPadding: 30, cornerMargin: 12
    )
    /// A 13-inch MacBook: 1440×900 minus the Dock and menu bar.
    private let laptop = CGRect(x: 0, y: 85, width: 1440, height: 785)

    @Test func shortStackIsExactlyAsTallAsItsCards() {
        let frame = layout.panelFrame(cardCount: 2, visibleFrame: laptop)
        #expect(frame.height == CGFloat(2 * 171 + 10 + 60))
        #expect(frame.height == layout.contentHeight(cardCount: 2))
    }

    @Test func cardsSitInTheCornerWhateverTheCount() {
        for count in 1...15 {
            let frame = layout.panelFrame(cardCount: count, visibleFrame: laptop)
            #expect(frame.minX + layout.contentPadding == laptop.minX + 12)
            #expect(frame.minY + layout.contentPadding == laptop.minY + 12)
        }
    }

    @Test func tallStackStopsAtTheTopOfTheVisibleFrame() {
        // The regression: five cards ran 134 pt past a laptop's menu bar.
        for count in 5...15 {
            let frame = layout.panelFrame(cardCount: count, visibleFrame: laptop)
            #expect(frame.maxY == laptop.maxY)
            #expect(layout.contentHeight(cardCount: count) > frame.height)
        }
    }

    @Test func biggerDisplayShowsMoreBeforeScrolling() {
        let studio = CGRect(x: 0, y: 85, width: 2560, height: 1325)
        let frame = layout.panelFrame(cardCount: 6, visibleFrame: studio)
        #expect(frame.height == layout.contentHeight(cardCount: 6))
        #expect(frame.maxY < studio.maxY)
    }

    @Test func followsADisplayWithAnOffsetOrigin() {
        let secondary = CGRect(x: -1920, y: 300, width: 1920, height: 700)
        let frame = layout.panelFrame(cardCount: 9, visibleFrame: secondary)
        #expect(frame.minX == CGFloat(-1920 - 18))
        #expect(frame.maxY == secondary.maxY)
    }

    @Test func emptyStackKeepsRoomForOneCard() {
        // The panel outlives its last card's removal animation.
        #expect(layout.contentHeight(cardCount: 0) == layout.contentHeight(cardCount: 1))
    }
}
