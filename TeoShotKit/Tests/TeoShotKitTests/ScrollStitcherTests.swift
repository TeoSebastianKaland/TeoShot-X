import CoreGraphics
import Foundation
import Testing
@testable import TeoShotKit

// MARK: - Fixture

/// Synthetic scroll content: a gradient backdrop with deterministic
/// text-like dark bands, so every row has a distinct signature except
/// where a test wants uniformity. Pure CPU pixels — no SCK anywhere.
enum ScrollFixture {
    /// RGBA8 buffer, row-major top-down.
    static func makeTallSource(
        width: Int, height: Int, uniformBand: Range<Int>? = nil
    ) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var state: UInt64 = 0x2545F4914F6CDD1D
        func random() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
        for y in 0..<height {
            let inUniform = uniformBand?.contains(y) ?? false
            // "Text": 2-4 dark runs at deterministic positions per row.
            var darkRuns: [(Int, Int)] = []
            if !inUniform {
                for _ in 0..<(2 + Int(random() % 3)) {
                    let start = Int(random() % UInt64(max(1, width - 40)))
                    darkRuns.append((start, start + 12 + Int(random() % 28)))
                }
            }
            for x in 0..<width {
                let i = (y * width + x) * 4
                let isDark = darkRuns.contains { x >= $0.0 && x < $0.1 }
                if isDark {
                    pixels[i] = 20; pixels[i + 1] = 24; pixels[i + 2] = 30
                } else {
                    pixels[i] = UInt8(200 - (x * 60 / max(1, width)))
                    // Uniform band rows must be IDENTICAL (y-independent),
                    // or they aren't low-texture to a row hasher.
                    pixels[i + 1] = inUniform ? 210 : UInt8(210 - (y % 37))
                    pixels[i + 2] = UInt8(180 + (x % 50))
                }
                pixels[i + 3] = 255
            }
        }
        return pixels
    }

    static func image(from pixels: [UInt8], width: Int, height: Int) -> CGImage {
        var copy = pixels
        return copy.withUnsafeMutableBytes { raw in
            CGContext(
                data: raw.baseAddress,
                width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!.makeImage()!
        }
    }

    /// Viewport slice [y, y+frameHeight) of the source, as a CGImage.
    static func slice(
        _ pixels: [UInt8], width: Int, y: Int, frameHeight: Int
    ) -> CGImage {
        let bytes = Array(pixels[(y * width * 4)..<((y + frameHeight) * width * 4)])
        return image(from: bytes, width: width, height: frameHeight)
    }

    /// Renders a CGImage back to RGBA8 for byte comparison.
    static func pixels(of image: CGImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
        out.withUnsafeMutableBytes { raw in
            let context = CGContext(
                data: raw.baseAddress,
                width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return out
    }
}

// MARK: - Tests

struct ScrollStitcherTests {
    private let width = 320
    private let frameHeight = 400

    @Test func reconstructsTheSourcePixelIdentically() throws {
        let sourceHeight = 2200
        let source = ScrollFixture.makeTallSource(width: width, height: sourceHeight)
        let stitcher = ScrollStitcher()

        // Overlapping viewports: 260px scroll steps → 140px overlap.
        var outcomes: [StitchAppendOutcome] = []
        var y = 0
        while y + frameHeight <= sourceHeight {
            outcomes.append(try stitcher.append(
                ScrollFixture.slice(source, width: width, y: y, frameHeight: frameHeight)
            ))
            y += 260
        }
        // Final flush to the very bottom.
        outcomes.append(try stitcher.append(ScrollFixture.slice(
            source, width: width, y: sourceHeight - frameHeight, frameHeight: frameHeight
        )))

        let result = try stitcher.finish()
        #expect(result.image.width == width)
        #expect(result.image.height == sourceHeight, "every source row exactly once")
        #expect(ScrollFixture.pixels(of: result.image) == source,
                "stitched output must be pixel-identical to the tall source")
        #expect(outcomes[0] == .startedCanvas)
        #expect(result.joins == outcomes.count - 1)
        #expect(result.duplicates == 0)
        #expect(result.gaps == 0)
        #expect(result.ambiguousJoins == 0)
    }

    @Test func duplicateFramesCollapse() throws {
        let sourceHeight = 1200
        let source = ScrollFixture.makeTallSource(width: width, height: sourceHeight)
        let stitcher = ScrollStitcher()

        var duplicateOutcomes = 0
        var y = 0
        while y + frameHeight <= sourceHeight {
            let frame = ScrollFixture.slice(source, width: width, y: y, frameHeight: frameHeight)
            try stitcher.append(frame)
            // The scroll paused: the same viewport arrives twice more.
            if try stitcher.append(frame) == .duplicate { duplicateOutcomes += 1 }
            if try stitcher.append(frame) == .duplicate { duplicateOutcomes += 1 }
            y += 200
        }

        let result = try stitcher.finish()
        #expect(result.duplicates == duplicateOutcomes)
        #expect(result.duplicates > 0)
        #expect(result.image.height <= sourceHeight, "duplicates must add no rows")
        #expect(ScrollFixture.pixels(of: result.image)
                == Array(source[0..<(result.image.height * width * 4)]))
    }

    @Test func noOverlapProducesButtJoinAndGapReport() throws {
        let sourceHeight = 1600
        let source = ScrollFixture.makeTallSource(width: width, height: sourceHeight)
        let stitcher = ScrollStitcher()

        // Scroll step 400 == frame height: adjacent, zero shared rows.
        for y in stride(from: 0, through: sourceHeight - frameHeight, by: frameHeight) {
            let outcome = try stitcher.append(
                ScrollFixture.slice(source, width: width, y: y, frameHeight: frameHeight)
            )
            if y == 0 {
                #expect(outcome == .startedCanvas)
            } else {
                #expect(outcome == .gapButtJoin)
            }
        }

        let result = try stitcher.finish()
        #expect(result.gaps == 3)
        #expect(result.joins == 0)
        // Adjacent butt-joins happen to reconstruct exactly — the flag is
        // the difference between this and a real join.
        #expect(ScrollFixture.pixels(of: result.image) == source)
    }

    @Test func overshootLosesContentButIsFlagged() throws {
        let sourceHeight = 1300
        let source = ScrollFixture.makeTallSource(width: width, height: sourceHeight)
        let stitcher = ScrollStitcher()

        // Scrolled too fast: 450px steps skip 50 rows per jump.
        try stitcher.append(ScrollFixture.slice(source, width: width, y: 0, frameHeight: frameHeight))
        try stitcher.append(ScrollFixture.slice(source, width: width, y: 450, frameHeight: frameHeight))
        try stitcher.append(ScrollFixture.slice(source, width: width, y: 900, frameHeight: frameHeight))

        let result = try stitcher.finish()
        #expect(result.gaps == 2, "both jumps must be reported")
        #expect(result.image.height == frameHeight * 3, "butt-joined, nothing invented")
    }

    @Test func insetsCropStickyChromeBeforeMatching() throws {
        let sourceHeight = 1400
        let headerRows = 24
        let scrollbarColumns = 12
        let fullWidth = width + scrollbarColumns
        let source = ScrollFixture.makeTallSource(width: width, height: sourceHeight)

        // Every frame: a constant header band pasted on top + a constant
        // "scrollbar" column on the right, around the scrolled content.
        func chromedFrame(y: Int) -> CGImage {
            var bytes = [UInt8]()
            let contentRows = frameHeight
            for row in 0..<(headerRows + contentRows) {
                for x in 0..<fullWidth {
                    if row < headerRows {
                        bytes.append(contentsOf: [90, 90, 200, 255]) // header
                    } else if x >= width {
                        bytes.append(contentsOf: [140, 140, 140, 255]) // scrollbar
                    } else {
                        let src = ((y + row - headerRows) * width + x) * 4
                        bytes.append(contentsOf: source[src..<(src + 4)])
                    }
                }
            }
            return ScrollFixture.image(from: bytes, width: fullWidth, height: headerRows + contentRows)
        }

        let stitcher = ScrollStitcher(options: StitchOptions(
            insets: StitchInsets(top: headerRows, right: scrollbarColumns)
        ))
        for y in stride(from: 0, through: sourceHeight - frameHeight, by: 250) {
            try stitcher.append(chromedFrame(y: y))
        }
        let lastY = sourceHeight - frameHeight
        try stitcher.append(chromedFrame(y: lastY))

        let result = try stitcher.finish()
        #expect(result.image.width == width, "scrollbar columns cropped")
        #expect(result.image.height == sourceHeight)
        #expect(result.gaps == 0, "the sticky header must not break matching")
        #expect(ScrollFixture.pixels(of: result.image) == source,
                "output is the pure content, no header, no scrollbar")
    }

    @Test func lowTextureOverlapIsFlaggedAmbiguous() throws {
        let sourceHeight = 1200
        // A long uniform band covers the whole overlap window of one join.
        let source = ScrollFixture.makeTallSource(
            width: width, height: sourceHeight, uniformBand: 350..<800
        )
        let stitcher = ScrollStitcher()

        try stitcher.append(ScrollFixture.slice(source, width: width, y: 0, frameHeight: frameHeight))
        // Overlap region 300..<700 lies fully inside the uniform band? 350..700 uniform,
        // rows 300..350 textured — choose step so overlap is 400..<700: y=400, overlap rows 400..<700 ⊂ band.
        let outcome = try stitcher.append(
            ScrollFixture.slice(source, width: width, y: 400, frameHeight: frameHeight)
        )

        guard case .ambiguousJoin = outcome else {
            Issue.record("expected ambiguousJoin, got \(outcome)")
            return
        }
        let result = try #require(try? stitcher.finish())
        #expect(result.ambiguousJoins == 1)
        #expect(result.joins == 0)
    }

    @Test func subpixelStyleNoiseStillJoinsViaFuzzyPath() throws {
        // Smooth scrolling re-renders glyphs at new subpixel phases: the
        // same content comes back near-identical, not byte-identical.
        let sourceHeight = 1000
        let source = ScrollFixture.makeTallSource(width: width, height: sourceHeight)
        let stitcher = ScrollStitcher()

        try stitcher.append(ScrollFixture.slice(source, width: width, y: 0, frameHeight: frameHeight))

        // Second viewport at y=260 (140 rows of true overlap), every pixel
        // nudged ±2 — exact hashing must fail, fuzzy must find the seam.
        let start = 260 * width * 4
        var noisy = Array(source[start..<(start + frameHeight * width * 4)])
        var state: UInt64 = 0x9E3779B97F4A7C15
        for i in stride(from: 0, to: noisy.count, by: 4) {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            let delta = Int(state % 5) - 2
            for c in 0..<3 {
                noisy[i + c] = UInt8(max(0, min(255, Int(noisy[i + c]) + delta)))
            }
        }
        let outcome = try stitcher.append(
            ScrollFixture.image(from: noisy, width: width, height: frameHeight)
        )

        #expect(outcome == .joined(addedRows: 260),
                "fuzzy fallback must find the 140-row overlap under noise")
        let result = try stitcher.finish()
        #expect(result.image.height == 660)
        #expect(result.joins == 1)
        #expect(result.gaps == 0)
    }

    @Test func periodicContentFuzzyJoinIsFlaggedNotSilent() throws {
        // Pathologically periodic content (identical repeated visual rows
        // with a 26-row pitch, plus faint per-pixel noise so exact hashing
        // can't shortcut): local matching cannot know the true offset, so
        // ANY fuzzy join here must be flagged ambiguous.
        let sourceHeight = 1000
        let width = self.width
        var pixels = [UInt8](repeating: 0, count: width * sourceHeight * 4)
        for y in 0..<sourceHeight {
            let phase = y % 26
            for x in 0..<width {
                let i = (y * width + x) * 4
                let dark = phase < 12 && x % 40 < 22
                pixels[i] = dark ? 30 : 235
                pixels[i + 1] = dark ? 32 : 235
                pixels[i + 2] = dark ? 36 : 235
                pixels[i + 3] = 255
            }
        }
        var state: UInt64 = 0xDEADBEEFCAFE
        func noisy(_ slice: [UInt8]) -> [UInt8] {
            var out = slice
            for i in stride(from: 0, to: out.count, by: 4) {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                let delta = Int(state % 3) - 1
                out[i] = UInt8(max(0, min(255, Int(out[i]) + delta)))
            }
            return out
        }

        let stitcher = ScrollStitcher()
        let first = Array(pixels[0..<(frameHeight * width * 4)])
        try stitcher.append(ScrollFixture.image(from: noisy(first), width: width, height: frameHeight))
        let second = Array(pixels[(260 * width * 4)..<((260 + frameHeight) * width * 4)])
        let outcome = try stitcher.append(
            ScrollFixture.image(from: noisy(second), width: width, height: frameHeight)
        )

        switch outcome {
        case .ambiguousJoin, .gapButtJoin, .duplicate:
            break // all honest outcomes for unalignable content
        case .joined, .startedCanvas:
            Issue.record("periodic content must never yield a CONFIDENT join, got \(outcome)")
        }
    }

    @Test func memoryStaysCanvasPlusOneFrame() throws {
        let sourceHeight = 1000
        let source = ScrollFixture.makeTallSource(width: width, height: sourceHeight)
        let stitcher = ScrollStitcher()

        let frame = ScrollFixture.slice(source, width: width, y: 0, frameHeight: frameHeight)
        try stitcher.append(frame)
        let afterFirst = stitcher.debugRetainedBytes

        // 60 duplicate appends: retained memory must not move at all —
        // an implementation buffering frames would grow ~60×.
        for _ in 0..<60 {
            try stitcher.append(frame)
        }
        #expect(stitcher.debugRetainedBytes == afterFirst,
                "duplicates must retain nothing")

        // A real scroll: retained ≈ canvas + one frame (+ hash ledger),
        // with only Array growth slack on top.
        for y in stride(from: 200, through: sourceHeight - frameHeight, by: 200) {
            try stitcher.append(ScrollFixture.slice(source, width: width, y: y, frameHeight: frameHeight))
        }
        let canvasBytes = stitcher.canvasRowCount * width * 4
        let frameBytes = frameHeight * width * 4
        #expect(stitcher.debugRetainedBytes < (canvasBytes + frameBytes) * 2 + 64 * 1024,
                "no frame history: bounded by output size, not append count")
    }

    @Test func sizeMismatchAndEmptyFinishThrow() throws {
        let source = ScrollFixture.makeTallSource(width: width, height: 800)
        let stitcher = ScrollStitcher()

        #expect(throws: StitchError.noFrames) { _ = try stitcher.finish() }

        try stitcher.append(ScrollFixture.slice(source, width: width, y: 0, frameHeight: frameHeight))
        let narrow = ScrollFixture.makeTallSource(width: width - 10, height: frameHeight)
        #expect(throws: StitchError.frameSizeMismatch) {
            try stitcher.append(ScrollFixture.image(from: narrow, width: width - 10, height: frameHeight))
        }
    }

    @Test func singleFramePassesThrough() throws {
        let source = ScrollFixture.makeTallSource(width: width, height: frameHeight)
        let stitcher = ScrollStitcher()
        try stitcher.append(ScrollFixture.image(from: source, width: width, height: frameHeight))
        let result = try stitcher.finish()
        #expect(result.image.height == frameHeight)
        #expect(result.joins == 0 && result.gaps == 0 && result.duplicates == 0)
        #expect(ScrollFixture.pixels(of: result.image) == source)
    }
}
