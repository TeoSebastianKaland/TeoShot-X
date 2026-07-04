import CoreGraphics
import Foundation
import Testing
@testable import TeoShotKit

struct RedactionRenderingTests {
    /// High-contrast base: alternating 2px black/white vertical stripes —
    /// maximal local variance, so redaction collapse is measurable.
    private func stripedImage(width: Int = 120, height: Int = 80) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        for x in stride(from: 0, to: width, by: 4) {
            context.fill(CGRect(x: x, y: 0, width: 2, height: height))
        }
        return context.makeImage()!
    }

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

    /// Standard deviation of the red channel over a pixel rect.
    private func redStdDev(of image: CGImage, in rect: CGRect) -> Double {
        var values: [Double] = []
        for x in Int(rect.minX)..<Int(rect.maxX) where x.isMultiple(of: 1) {
            for y in Int(rect.minY)..<Int(rect.maxY) {
                values.append(Double(rgba(of: image, x: x, y: y)[0]))
            }
        }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)
        return variance.squareRoot()
    }

    @Test func pixelateCollapsesVarianceInsideTheRegionOnly() throws {
        var document = AnnotationDocument(original: stripedImage(), scale: 1)
        document.add(.pixelate(PixelateAnnotation(
            rect: CGRect(x: 20, y: 20, width: 40, height: 40), blockSize: 40
        )))
        let rendered = try #require(AnnotationRenderer.render(document))

        // Stripes have huge deviation; one 40pt block has almost none.
        let inside = redStdDev(of: rendered, in: CGRect(x: 25, y: 25, width: 30, height: 10))
        let outside = redStdDev(of: rendered, in: CGRect(x: 70, y: 25, width: 30, height: 10))
        #expect(inside < 15, "pixelated region should be near-uniform, got stddev \(inside)")
        #expect(outside > 80, "outside the region stripes must survive, got stddev \(outside)")
    }

    @Test func blurSmoothsStripesTowardMidGray() throws {
        var document = AnnotationDocument(original: stripedImage(), scale: 1)
        document.add(.blur(BlurAnnotation(
            rect: CGRect(x: 20, y: 20, width: 40, height: 40), radius: 10
        )))
        let rendered = try #require(AnnotationRenderer.render(document))

        // Black/white stripes blur to mid gray; crisp stripes are 0 or 255.
        let center = rgba(of: rendered, x: 40, y: 40)
        #expect(center[0] > 60 && center[0] < 200, "blurred pixel should be mixed, got \(center[0])")
        let inside = redStdDev(of: rendered, in: CGRect(x: 30, y: 30, width: 20, height: 8))
        #expect(inside < 40)
    }

    @Test func redactionRespectsLayerOrder() throws {
        // A red fill UNDER the pixelation gets smeared into the block
        // average; a red fill drawn ON TOP stays pure.
        var document = AnnotationDocument(original: stripedImage(), scale: 1)
        let red = AnnotationColor(red: 1, green: 0, blue: 0)
        document.add(.rectangle(RectangleAnnotation(
            rect: CGRect(x: 20, y: 20, width: 20, height: 40), color: red, lineWidth: 1, fill: red
        )))
        document.add(.pixelate(PixelateAnnotation(
            rect: CGRect(x: 20, y: 20, width: 40, height: 40), blockSize: 40
        )))
        document.add(.rectangle(RectangleAnnotation(
            rect: CGRect(x: 44, y: 24, width: 12, height: 12), color: red, lineWidth: 1, fill: red
        )))
        let rendered = try #require(AnnotationRenderer.render(document))

        // Under: the 40pt block averages red fill + stripes → not pure red.
        let under = rgba(of: rendered, x: 25, y: 40)
        #expect(under[0] < 240 || under[1] > 30, "under-layer fill must be averaged by the block")
        // Over: drawn after the redaction → pure red survives.
        let over = rgba(of: rendered, x: 50, y: 30)
        #expect(over[0] > 240 && over[1] < 30)
    }

    @Test func redactionHonorsCropOffsets() throws {
        var document = AnnotationDocument(original: stripedImage(), scale: 1)
        document.add(.pixelate(PixelateAnnotation(
            rect: CGRect(x: 40, y: 30, width: 30, height: 30), blockSize: 30
        )))
        document.setCrop(CGRect(x: 30, y: 20, width: 60, height: 50))
        let rendered = try #require(AnnotationRenderer.render(document))

        #expect(rendered.width == 60)
        // Doc (40,30)-(70,60) is crop-local (10,10)-(40,40): uniform there…
        let inside = redStdDev(of: rendered, in: CGRect(x: 15, y: 15, width: 20, height: 8))
        #expect(inside < 15)
        // …stripes intact left of it (crop-local x < 10).
        let outside = redStdDev(of: rendered, in: CGRect(x: 0, y: 15, width: 9, height: 8))
        #expect(outside > 60)
    }

    @Test func originalBitmapUntouchedByRedactionRendering() throws {
        let original = stripedImage()
        let bytesBefore = try #require(original.dataProvider?.data as Data?)
        var document = AnnotationDocument(original: original, scale: 1)
        document.add(.blur(BlurAnnotation(rect: CGRect(x: 0, y: 0, width: 120, height: 80), radius: 20)))
        document.add(.pixelate(PixelateAnnotation(rect: CGRect(x: 10, y: 10, width: 50, height: 50), blockSize: 25)))

        _ = AnnotationRenderer.render(document)
        _ = AnnotationRenderer.render(document)

        #expect(original.dataProvider?.data as Data? == bytesBefore)
    }
}
