import CoreGraphics
import Foundation
import Testing
@testable import TeoShotKit

struct AnnotationRendererTests {
    private func whiteImage(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// x/y in pixels from the TOP-LEFT of the image.
    private func rgba(of image: CGImage, x: Int, y: Int) -> [UInt8] {
        let context = CGContext(
            data: nil, width: 1, height: 1,
            bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(
            x: -CGFloat(x), y: -CGFloat(image.height - 1 - y),
            width: CGFloat(image.width), height: CGFloat(image.height)
        ))
        let data = context.data!.bindMemory(to: UInt8.self, capacity: 4)
        return [data[0], data[1], data[2], data[3]]
    }

    private func isRed(_ p: [UInt8]) -> Bool { p[0] > 180 && p[1] < 90 && p[2] < 90 }
    private func isWhite(_ p: [UInt8]) -> Bool { p[0] > 240 && p[1] > 240 && p[2] > 240 }

    private let red = AnnotationColor(red: 1, green: 0, blue: 0)

    @Test func rendersAtDocumentPixelSize() throws {
        let document = AnnotationDocument(original: whiteImage(width: 200, height: 120), scale: 2)
        let rendered = try #require(AnnotationRenderer.render(document))
        #expect(rendered.width == 200)
        #expect(rendered.height == 120)
    }

    @Test func filledRectangleRendersAtItsCoordinates() throws {
        var document = AnnotationDocument(original: whiteImage(width: 100, height: 60), scale: 1)
        document.add(.rectangle(RectangleAnnotation(
            rect: CGRect(x: 20, y: 10, width: 30, height: 20),
            color: red, lineWidth: 2, fill: red
        )))
        let rendered = try #require(AnnotationRenderer.render(document))

        #expect(isRed(rgba(of: rendered, x: 35, y: 20)))   // inside
        #expect(isWhite(rgba(of: rendered, x: 10, y: 5)))  // outside
        #expect(isWhite(rgba(of: rendered, x: 60, y: 40))) // outside, past maxX/maxY
    }

    @Test func retinaScaleMapsPointsToPixels() throws {
        // At 2x, a fill at point (10,10)-(20,20) must land at pixel (20,20)-(40,40).
        var document = AnnotationDocument(original: whiteImage(width: 200, height: 120), scale: 2)
        document.add(.rectangle(RectangleAnnotation(
            rect: CGRect(x: 10, y: 10, width: 10, height: 10),
            color: red, lineWidth: 1, fill: red
        )))
        let rendered = try #require(AnnotationRenderer.render(document))

        #expect(isRed(rgba(of: rendered, x: 30, y: 30)))   // center of the fill
        #expect(isWhite(rgba(of: rendered, x: 15, y: 30))) // left of it
        #expect(isWhite(rgba(of: rendered, x: 45, y: 30))) // right of it
    }

    @Test func cropRendersOnlyTheVisibleRegionAndShiftsCoordinates() throws {
        var document = AnnotationDocument(original: whiteImage(width: 100, height: 60), scale: 1)
        document.add(.rectangle(RectangleAnnotation(
            rect: CGRect(x: 30, y: 20, width: 10, height: 10),
            color: red, lineWidth: 1, fill: red
        )))
        document.setCrop(CGRect(x: 25, y: 15, width: 50, height: 30))
        let rendered = try #require(AnnotationRenderer.render(document))

        #expect(rendered.width == 50)
        #expect(rendered.height == 30)
        // Document point (35, 25) is crop-local (10, 10).
        #expect(isRed(rgba(of: rendered, x: 10, y: 10)))
        #expect(isWhite(rgba(of: rendered, x: 2, y: 2)))
    }

    @Test func counterRendersFilledCircleAtCenter() throws {
        var document = AnnotationDocument(original: whiteImage(width: 100, height: 60), scale: 1)
        var counter = document.addCounter(at: CGPoint(x: 50, y: 30))
        counter.color = red
        document.update(.counter(counter))
        let rendered = try #require(AnnotationRenderer.render(document))

        // Just inside the rim (avoids the white numeral at dead center).
        #expect(isRed(rgba(of: rendered, x: 50 - Int(counter.diameter / 2) + 3, y: 30)))
        // Outside the circle.
        #expect(isWhite(rgba(of: rendered, x: 50, y: 30 - Int(counter.diameter / 2) - 4)))
    }

    @Test func highlighterMultipliesInsteadOfPainting() throws {
        // Black "text" stripe on white. A marker must tint the white and
        // KEEP the black legible; opaque paint would bury both in yellow.
        let base: CGImage = {
            let context = CGContext(
                data: nil, width: 100, height: 40,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 40))
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 18, width: 100, height: 4)) // rows 18-21 from bottom
            return context.makeImage()!
        }()
        var document = AnnotationDocument(original: base, scale: 1)
        document.add(.highlighter(HighlighterAnnotation(
            points: [CGPoint(x: 10, y: 20), CGPoint(x: 90, y: 20)], lineWidth: 18
        )))
        let rendered = try #require(AnnotationRenderer.render(document))

        // White under the stroke → yellow tint (red+green high, blue low).
        let tinted = rgba(of: rendered, x: 50, y: 12)
        #expect(tinted[0] > 200 && tinted[1] > 170 && tinted[2] < 120)
        // Black "text" under the stroke stays dark — still readable.
        let ink = rgba(of: rendered, x: 50, y: 20)
        #expect(ink[0] < 90 && ink[1] < 90 && ink[2] < 90)
    }

    @Test func originalBitmapIsByteIdenticalAfterAnyOperationSequence() throws {
        let original = whiteImage(width: 100, height: 60)
        let bytesBefore = try #require(original.dataProvider?.data as Data?)

        var history = DocumentHistory(document: AnnotationDocument(original: original, scale: 1))
        for annotation in [
            Annotation.rectangle(RectangleAnnotation(
                rect: CGRect(x: 0, y: 0, width: 100, height: 60), color: red, lineWidth: 10, fill: red
            )),
            .text(TextAnnotation(text: "over the top", origin: CGPoint(x: 5, y: 5))),
            .highlighter(HighlighterAnnotation(points: [CGPoint(x: 0, y: 30), CGPoint(x: 100, y: 30)])),
        ] {
            history.perform { $0.add(annotation) }
        }
        history.perform { $0.setCrop(CGRect(x: 10, y: 10, width: 40, height: 40)) }
        _ = AnnotationRenderer.render(history.document)
        history.undo()
        history.redo()
        _ = AnnotationRenderer.render(history.document)

        let bytesAfter = try #require(history.document.original.dataProvider?.data as Data?)
        #expect(bytesAfter == bytesBefore)
        #expect(history.document.original === original)
    }
}
