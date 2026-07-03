import AppKit
import Testing
@testable import TeoShotKit

@MainActor
struct CapturePasteboardTests {
    @Test func writesAPastableImageSizedInPoints() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let result = makeTestResult(scale: 2)

        let wrote = CapturePasteboard.write(result, to: pasteboard)

        #expect(wrote)
        let images = pasteboard.readObjects(forClasses: [NSImage.self]) as? [NSImage]
        let image = try #require(images?.first)
        // 4x2 pixels at 2x scale must paste as 2x1 points.
        #expect(image.size == result.pointSize)
    }

    @Test func replacesPreviousPasteboardContents() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("stale", forType: .string)

        CapturePasteboard.write(makeTestResult(), to: pasteboard)

        #expect(pasteboard.string(forType: .string) == nil)
        #expect(pasteboard.canReadObject(forClasses: [NSImage.self]))
    }
}
