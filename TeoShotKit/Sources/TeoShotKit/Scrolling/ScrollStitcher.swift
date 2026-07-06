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

    public init(insets: StitchInsets = .none, minimumOverlapRows: Int = 24) {
        self.insets = insets
        self.minimumOverlapRows = max(1, minimumOverlapRows)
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
        canvas.capacity + frameBuffer.capacity + canvasRowHashes.capacity * 8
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
        framesAppended += 1

        if canvasRowHashes.isEmpty {
            appendFrameRows(from: 0, rowHashes: rowHashes)
            return .startedCanvas
        }

        guard let overlap = largestOverlap(frameRowHashes: rowHashes) else {
            gaps += 1
            appendFrameRows(from: 0, rowHashes: rowHashes)
            return .gapButtJoin
        }

        if overlap == frameHeight {
            duplicates += 1
            return .duplicate
        }

        let added = frameHeight - overlap
        appendFrameRows(from: overlap, rowHashes: rowHashes)
        if isLowTexture(rowHashes[0..<overlap]) {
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

    /// Copies frame rows [from, frameHeight) onto the canvas and extends
    /// the row-hash ledger in lockstep. Array append keeps growth
    /// amortized; capacity is the canvas, not the history.
    private func appendFrameRows(from firstRow: Int, rowHashes: [UInt64]) {
        let byteStart = firstRow * bytesPerRow
        canvas.append(contentsOf: frameBuffer[byteStart...])
        canvasRowHashes.append(contentsOf: rowHashes[firstRow...])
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
