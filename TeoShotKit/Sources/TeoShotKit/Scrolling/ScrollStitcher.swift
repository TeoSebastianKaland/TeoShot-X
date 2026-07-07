import CoreGraphics
import Foundation

/// Pixels cropped off every incoming frame before matching — sticky
/// headers/toolbars (top), scrollbars (right), and their counterparts.
public struct StitchInsets: Equatable, Sendable {
    public var top: Int
    public var bottom: Int
    public var left: Int
    public var right: Int

    public init(top: Int = 0, bottom: Int = 0, left: Int = 0, right: Int = 0) {
        self.top = max(0, top)
        self.bottom = max(0, bottom)
        self.left = max(0, left)
        self.right = max(0, right)
    }

    public static let none = StitchInsets()
}

public struct StitchOptions: Equatable, Sendable {
    public var insets: StitchInsets
    /// Fewer shared rows than this is treated as no overlap (a gap), not
    /// a join — tiny accidental matches on repeating content are worse
    /// than an honest butt-join.
    public var minimumOverlapRows: Int
    /// Chunks per row for the tolerant signature (see fuzzy matching).
    public var fuzzyBuckets: Int
    /// Accept a fuzzy overlap when the mean per-bucket absolute distance
    /// (0–255 luminance scale) stays at or below this. Smooth-scrolled
    /// AppKit content re-renders glyphs at new subpixel phases, so real
    /// scrolls are near-identical, not byte-identical.
    public var fuzzyTolerance: Double

    public init(
        insets: StitchInsets = .none,
        minimumOverlapRows: Int = 24,
        fuzzyBuckets: Int = 16,
        fuzzyTolerance: Double = 4
    ) {
        self.insets = insets
        self.minimumOverlapRows = max(1, minimumOverlapRows)
        self.fuzzyBuckets = max(4, fuzzyBuckets)
        self.fuzzyTolerance = max(0, fuzzyTolerance)
    }
}

/// What one appended frame did to the canvas — the per-frame truth the
/// session UI can narrate and the tests assert on.
public enum StitchAppendOutcome: Equatable, Sendable {
    /// First frame; it becomes the canvas.
    case startedCanvas
    /// Full overlap with the canvas tail: nothing new, frame skipped.
    case duplicate
    /// Partial overlap found; only the rows below the seam were added.
    case joined(addedRows: Int)
    /// Overlap found, but the matched region is low-texture (near-uniform
    /// rows) — the join used the largest plausible overlap and may be off.
    case ambiguousJoin(addedRows: Int)
    /// No plausible overlap: the frame was butt-joined below the canvas.
    /// Content between the two frames, if any, is missing.
    case gapButtJoin
}

public struct StitchResult: Sendable {
    public let image: CGImage
    public let framesAppended: Int
    public let joins: Int
    public let duplicates: Int
    public let gaps: Int
    public let ambiguousJoins: Int
}

public enum StitchError: Error, Equatable, Sendable {
    case noFrames
    /// Frames must all share one size (after insets); a resize mid-scroll
    /// means the source region changed and the stitch is void.
    case frameSizeMismatch
    case frameTooSmall
    case imageCreationFailed
}

/// Seam-joins an ordered, downward-scrolling frame sequence into one tall
/// image. Pure accumulator: holds ONLY the growing canvas buffer and one
/// reusable frame buffer — never the frame history — so memory is bounded
/// by the output size, not the scroll duration.
///
/// Overlap detection is exact row-signature matching: the largest suffix
/// of the canvas that equals a prefix of the incoming frame wins. Exact
/// matching is correct here because frames are unscaled screen pixels of
/// the same region — scrolled content reproduces byte-identical rows.
///
/// v1 limits (deliberate, surfaced not silent):
/// - Downward scrolling only. Upward motion produces no suffix/prefix
///   match and lands as a flagged gap, never a silent corruption.
/// - Sticky headers/scrollbars are handled by cropping `insets` off every
///   frame; there is no automatic chrome detection.
public final class ScrollStitcher {
    private let options: StitchOptions

    /// The growing canvas: RGBA8, top-to-bottom row-major.
    private var canvas: [UInt8] = []
    /// One signature per canvas row, appended in lockstep with `canvas`.
    private var canvasRowHashes: [UInt64] = []
    /// Tolerant per-row signature: `fuzzyBuckets` luminance means per row,
    /// flattened. Drives the fuzzy fallback when exact hashing fails.
    private var canvasRowReduced: [UInt16] = []
    /// Per-row signal spread (max-min of its bucket means). Blank rows
    /// carry no alignment information and must not vote in fuzzy matching.
    private var canvasRowSpread: [UInt16] = []
    /// Reused for every incoming frame (allocated once per frame size).
    private var frameBuffer: [UInt8] = []

    private var width = 0
    private var frameHeight = 0
    private var bytesPerRow: Int { width * 4 }

    private(set) public var framesAppended = 0
    private(set) public var joins = 0
    private(set) public var duplicates = 0
    private(set) public var gaps = 0
    private(set) public var ambiguousJoins = 0

    public var canvasRowCount: Int { canvasRowHashes.count }

    /// Bytes the stitcher retains between appends — the memory-model
    /// contract under test: canvas + one frame buffer, nothing per-append.
    var debugRetainedBytes: Int {
        canvas.capacity + frameBuffer.capacity
            + canvasRowHashes.capacity * 8
            + canvasRowReduced.capacity * 2 + canvasRowSpread.capacity * 2
    }

    public init(options: StitchOptions = StitchOptions()) {
        self.options = options
    }

    @discardableResult
    public func append(_ frame: CGImage) throws -> StitchAppendOutcome {
        let croppedWidth = frame.width - options.insets.left - options.insets.right
        let croppedHeight = frame.height - options.insets.top - options.insets.bottom
        guard croppedWidth > 0, croppedHeight > options.minimumOverlapRows else {
            throw StitchError.frameTooSmall
        }

        if framesAppended == 0 {
            width = croppedWidth
            frameHeight = croppedHeight
        } else {
            guard croppedWidth == width, croppedHeight == frameHeight else {
                throw StitchError.frameSizeMismatch
            }
        }

        try renderIntoFrameBuffer(frame)
        let rowHashes = frameRowHashes()
        let rowReduced = frameRowReduced()
        let rowSpread = Self.rowSpreads(of: rowReduced, buckets: options.fuzzyBuckets)
        framesAppended += 1

        if canvasRowHashes.isEmpty {
            appendFrameRows(from: 0, rowHashes: rowHashes,
                            rowReduced: rowReduced, rowSpread: rowSpread)
            return .startedCanvas
        }

        // Exact first (byte-identical content: duplicates, fixtures,
        // integer-pixel scrolls), tolerant second (real smooth scrolls).
        let overlap: Int
        var confident = true
        if let exact = largestOverlap(frameRowHashes: rowHashes) {
            overlap = exact
        } else if let fuzzy = fuzzyOverlap(
            frameRowReduced: rowReduced, frameRowSpread: rowSpread
        ) {
            overlap = fuzzy.overlap
            confident = fuzzy.confident
        } else {
            gaps += 1
            appendFrameRows(from: 0, rowHashes: rowHashes,
                            rowReduced: rowReduced, rowSpread: rowSpread)
            return .gapButtJoin
        }

        if overlap == frameHeight {
            duplicates += 1
            return .duplicate
        }

        let added = frameHeight - overlap
        appendFrameRows(from: overlap, rowHashes: rowHashes,
                        rowReduced: rowReduced, rowSpread: rowSpread)
        if !confident || isLowTexture(rowHashes[0..<overlap]) {
            ambiguousJoins += 1
            return .ambiguousJoin(addedRows: added)
        }
        joins += 1
        return .joined(addedRows: added)
    }

    public func finish() throws -> StitchResult {
        guard framesAppended > 0, !canvas.isEmpty else { throw StitchError.noFrames }
        let height = canvasRowCount
        guard let context = canvas.withUnsafeMutableBytes({ raw -> CGContext? in
            CGContext(
                data: raw.baseAddress,
                width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        }), let image = context.makeImage() else {
            throw StitchError.imageCreationFailed
        }
        return StitchResult(
            image: image,
            framesAppended: framesAppended,
            joins: joins,
            duplicates: duplicates,
            gaps: gaps,
            ambiguousJoins: ambiguousJoins
        )
    }

    // MARK: - Matching

    /// Largest L ≥ minimumOverlapRows where the canvas's last L row hashes
    /// equal the frame's first L. Largest wins: on repeating content the
    /// conservative reading is "we scrolled the least".
    private func largestOverlap(frameRowHashes: [UInt64]) -> Int? {
        let maxL = min(frameHeight, canvasRowHashes.count)
        guard maxL >= options.minimumOverlapRows else { return nil }
        let tailStart = canvasRowHashes.count
        var l = maxL
        while l >= options.minimumOverlapRows {
            var matches = true
            for i in 0..<l where canvasRowHashes[tailStart - l + i] != frameRowHashes[i] {
                matches = false
                break
            }
            if matches { return l }
            l -= 1
        }
        return nil
    }

    /// Tolerant fallback: minimize the mean per-bucket absolute luminance
    /// distance between the canvas tail and the frame prefix over all
    /// candidate overlaps; accept the best if within tolerance. Ties in
    /// quality resolve to the LARGER overlap (scan is largest-first with
    /// strict improvement), keeping the conservative reading.
    ///
    /// PERIODIC content (repeated visual rows — table stripes, identical
    /// list items) makes many offsets score almost equally: when a
    /// competing offset ≥8 rows away comes within `ambiguityMargin` of the
    /// best, the join is NOT confident and gets flagged upstream. Local
    /// matching cannot truly align such content; the flag is the honest
    /// part of the contract.
    private func fuzzyOverlap(
        frameRowReduced: [UInt16], frameRowSpread: [UInt16]
    ) -> (overlap: Int, confident: Bool)? {
        let buckets = options.fuzzyBuckets
        let maxL = min(frameHeight, canvasRowHashes.count)
        guard maxL >= options.minimumOverlapRows else { return nil }
        let canvasRows = canvasRowHashes.count
        let ambiguityMargin = 0.75
        let signalThreshold: UInt16 = 8

        var bestL = -1
        var bestDistance = Double.greatestFiniteMagnitude
        var distances = [Double](repeating: .greatestFiniteMagnitude,
                                 count: maxL + 1)
        var l = maxL
        while l >= options.minimumOverlapRows {
            // Only rows with signal (in EITHER side) vote: two blank rows
            // agree about nothing; blank-vs-text is a real mismatch.
            var total = 0
            var informativeRows = 0
            let canvasRowStart = canvasRows - l
            for row in 0..<l {
                let cSpread = canvasRowSpread[canvasRowStart + row]
                let fSpread = frameRowSpread[row]
                guard cSpread > signalThreshold || fSpread > signalThreshold else { continue }
                informativeRows += 1
                let cBase = (canvasRowStart + row) * buckets
                let fBase = row * buckets
                for b in 0..<buckets {
                    total += abs(Int(canvasRowReduced[cBase + b]) - Int(frameRowReduced[fBase + b]))
                }
            }
            // A candidate needs real signal mass to be considered at all.
            if informativeRows >= max(6, l / 16) {
                distances[l] = Double(total) / Double(informativeRows * buckets)
                if distances[l] < bestDistance {
                    bestDistance = distances[l]
                    bestL = l
                }
            }
            l -= 1
        }
        guard bestL >= 0, bestDistance <= options.fuzzyTolerance else { return nil }

        // Competing quality at offsets far from the winner.
        var competitor = Double.greatestFiniteMagnitude
        for candidate in options.minimumOverlapRows...maxL where abs(candidate - bestL) >= 8 {
            competitor = min(competitor, distances[candidate])
        }
        let confident = competitor - bestDistance > ambiguityMargin
        return (bestL, confident)
    }

    /// A matched overlap made of (near-)identical rows can align at many
    /// offsets equally well; fewer than 4 distinct signatures marks it.
    private func isLowTexture(_ overlapHashes: ArraySlice<UInt64>) -> Bool {
        Set(overlapHashes).count < 4
    }

    // MARK: - Buffers

    /// Draws the frame into the reusable RGBA8 buffer, applying insets by
    /// rendering the full frame shifted so the inset origin lands at 0,0.
    private func renderIntoFrameBuffer(_ frame: CGImage) throws {
        let needed = frameHeight * bytesPerRow
        if frameBuffer.count != needed {
            frameBuffer = [UInt8](repeating: 0, count: needed)
        }
        let ok = frameBuffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width, height: frameHeight,
                bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            // CG origin is bottom-left. Draw the full frame so that the
            // inset-cropped region exactly fills the context: x shifts
            // left by the left inset; y shifts so the BOTTOM inset row
            // lands at context y=0.
            context.interpolationQuality = .none
            context.draw(frame, in: CGRect(
                x: -CGFloat(options.insets.left),
                y: -CGFloat(options.insets.bottom),
                width: CGFloat(frame.width),
                height: CGFloat(frame.height)
            ))
            return true
        }
        guard ok else { throw StitchError.imageCreationFailed }
    }

    private func frameRowHashes() -> [UInt64] {
        var hashes = [UInt64]()
        hashes.reserveCapacity(frameHeight)
        frameBuffer.withUnsafeBytes { raw in
            let base = raw.baseAddress!
            for row in 0..<frameHeight {
                hashes.append(fnv1a(base + row * bytesPerRow, count: bytesPerRow))
            }
        }
        return hashes
    }

    /// Per-row bucket means of luminance ((R+G+B)/3, 0–255), flattened.
    private func frameRowReduced() -> [UInt16] {
        let buckets = options.fuzzyBuckets
        var reduced = [UInt16]()
        reduced.reserveCapacity(frameHeight * buckets)
        let chunk = max(1, width / buckets)
        frameBuffer.withUnsafeBytes { raw in
            let bytes = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            for row in 0..<frameHeight {
                let rowStart = row * bytesPerRow
                for b in 0..<buckets {
                    let xStart = b * chunk
                    let xEnd = b == buckets - 1 ? width : min(width, xStart + chunk)
                    var sum = 0
                    for x in xStart..<xEnd {
                        let p = rowStart + x * 4
                        sum += Int(bytes[p]) + Int(bytes[p + 1]) + Int(bytes[p + 2])
                    }
                    let count = max(1, xEnd - xStart) * 3
                    reduced.append(UInt16(sum / count))
                }
            }
        }
        return reduced
    }

    /// Copies frame rows [from, frameHeight) onto the canvas and extends
    /// the row-hash ledger in lockstep. Array append keeps growth
    /// amortized; capacity is the canvas, not the history.
    private func appendFrameRows(
        from firstRow: Int, rowHashes: [UInt64],
        rowReduced: [UInt16], rowSpread: [UInt16]
    ) {
        let byteStart = firstRow * bytesPerRow
        canvas.append(contentsOf: frameBuffer[byteStart...])
        canvasRowHashes.append(contentsOf: rowHashes[firstRow...])
        canvasRowReduced.append(contentsOf: rowReduced[(firstRow * options.fuzzyBuckets)...])
        canvasRowSpread.append(contentsOf: rowSpread[firstRow...])
    }

    /// Max-min of each row's bucket means: ~0 for blank rows, large for
    /// rows crossed by glyphs or edges.
    static func rowSpreads(of reduced: [UInt16], buckets: Int) -> [UInt16] {
        let rows = reduced.count / buckets
        var spreads = [UInt16]()
        spreads.reserveCapacity(rows)
        for row in 0..<rows {
            var lo = UInt16.max
            var hi = UInt16.min
            for b in 0..<buckets {
                let v = reduced[row * buckets + b]
                lo = min(lo, v)
                hi = max(hi, v)
            }
            spreads.append(hi - lo)
        }
        return spreads
    }

    private func fnv1a(_ pointer: UnsafeRawPointer, count: Int) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        let bytes = pointer.assumingMemoryBound(to: UInt8.self)
        for i in 0..<count {
            hash ^= UInt64(bytes[i])
            hash = hash &* 0x100000001b3
        }
        return hash
    }
}
