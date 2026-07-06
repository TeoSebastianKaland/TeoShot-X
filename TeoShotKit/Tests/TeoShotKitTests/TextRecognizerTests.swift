import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import TeoShotKit

struct TextRecognizerTests {
    /// Black-on-white two-line test card rendered with CoreText:
    ///   HELLO WORLD
    ///   Testing 123
    private func makeTextImage() -> CGImage {
        let width = 900, height = 300
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("Helvetica" as CFString, 56, nil)
        func draw(_ text: String, atCGY y: CGFloat) {
            let attributed = NSAttributedString(string: text, attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 0, alpha: 1),
            ])
            let line = CTLineCreateWithAttributedString(attributed)
            context.textPosition = CGPoint(x: 60, y: y)
            CTLineDraw(line, context)
        }
        // CG y is bottom-up: the first reading line sits higher.
        draw("HELLO WORLD", atCGY: 190)
        draw("Testing 123", atCGY: 70)
        return context.makeImage()!
    }

    @Test func recognizesLinesTopToBottomWithText() async throws {
        let lines = try await TextRecognizer.recognize(in: makeTextImage())

        #expect(lines.count == 2)
        #expect(lines[0].text == "HELLO WORLD")
        #expect(lines[1].text == "Testing 123")
        #expect(TextRecognizer.joinedText(lines) == "HELLO WORLD\nTesting 123")
        #expect(lines[0].boundingBox.minY < lines[1].boundingBox.minY,
                "lines are ordered top to bottom in top-left image space")
    }

    @Test func wordBoxesAreSaneInImageSpace() async throws {
        let image = makeTextImage()
        let lines = try await TextRecognizer.recognize(in: image)
        let first = try #require(lines.first)

        #expect(first.words.map(\.text) == ["HELLO", "WORLD"])
        let hello = first.words[0].boundingBox
        let world = first.words[1].boundingBox
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)

        #expect(bounds.contains(hello) && bounds.contains(world),
                "word boxes live inside the image")
        #expect(!hello.isEmpty && !world.isEmpty)
        #expect(world.minX > hello.maxX - 5, "WORLD sits to the right of HELLO")
        #expect(abs(hello.midY - world.midY) < hello.height,
                "words of one line share a baseline band")
        // The word-snap contract: word boxes tile within their line's box.
        let lineBox = first.boundingBox.insetBy(dx: -8, dy: -8)
        #expect(lineBox.contains(hello) && lineBox.contains(world))
    }

    @Test func emptyImageYieldsNoLines() async throws {
        let context = CGContext(
            data: nil, width: 200, height: 200,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        let lines = try await TextRecognizer.recognize(in: context.makeImage()!)
        #expect(lines.isEmpty)
        #expect(TextRecognizer.joinedText(lines) == "")
    }
}
