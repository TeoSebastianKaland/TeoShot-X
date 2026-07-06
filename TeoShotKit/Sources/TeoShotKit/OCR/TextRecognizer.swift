import CoreGraphics
import Foundation
import Vision

public struct RecognizedWord: Equatable, Sendable {
    public let text: String
    /// Image-space PIXELS, top-left origin — the same space the annotation
    /// document uses, so word-snap can intersect stroke bounds with these
    /// rects directly.
    public let boundingBox: CGRect
}

public struct RecognizedLine: Equatable, Sendable {
    public let text: String
    public let boundingBox: CGRect
    public let words: [RecognizedWord]
}

/// On-device OCR via Vision — nothing leaves the machine. Returns lines
/// top-to-bottom with word-level boxes: the text feeds the clipboard
/// (Capture Text), and the word rects are the highlighter word-snap infra
/// deferred from M2 — the editor can run this on its document bitmap and
/// snap highlighter strokes to intersecting word boxes.
public enum TextRecognizer {
    public static func recognize(in image: CGImage) async throws -> [RecognizedLine] {
        try await Task.detached(priority: .userInitiated) {
            try recognizeSync(in: image)
        }.value
    }

    /// Clipboard form: line texts joined by newlines.
    public static func joinedText(_ lines: [RecognizedLine]) -> String {
        lines.map(\.text).joined(separator: "\n")
    }

    private static func recognizeSync(in image: CGImage) throws -> [RecognizedLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        let imageSize = CGSize(width: image.width, height: image.height)
        let observations = request.results ?? []
        return observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return RecognizedLine(
                text: candidate.string,
                boundingBox: pixelRect(observation.boundingBox, in: imageSize),
                words: words(of: candidate, in: imageSize)
            )
        }
        .sorted { $0.boundingBox.minY < $1.boundingBox.minY }
    }

    /// Whitespace-split words with their own boxes, asked from the
    /// candidate per word range. A word Vision can't box falls back to the
    /// line box rather than being dropped — snap infra prefers a coarse
    /// rect over a missing word.
    private static func words(
        of candidate: VNRecognizedText, in imageSize: CGSize
    ) -> [RecognizedWord] {
        let string = candidate.string
        var result: [RecognizedWord] = []
        var searchStart = string.startIndex
        for piece in string.split(separator: " ") {
            guard let range = string.range(of: piece, range: searchStart..<string.endIndex) else {
                continue
            }
            searchStart = range.upperBound
            let box = (try? candidate.boundingBox(for: range))?.boundingBox
            result.append(RecognizedWord(
                text: String(piece),
                boundingBox: pixelRect(
                    box ?? candidate.boundingBox(entireString: string),
                    in: imageSize
                )
            ))
        }
        return result
    }

    /// Vision reports normalized rects with a BOTTOM-left origin; the
    /// annotation/document space is pixel top-left.
    private static func pixelRect(_ normalized: CGRect, in imageSize: CGSize) -> CGRect {
        CGRect(
            x: normalized.origin.x * imageSize.width,
            y: (1 - normalized.origin.y - normalized.height) * imageSize.height,
            width: normalized.width * imageSize.width,
            height: normalized.height * imageSize.height
        )
    }
}

private extension VNRecognizedText {
    /// Whole-string bounding box as a normalized rect (fallback for words
    /// Vision refuses to box individually).
    func boundingBox(entireString string: String) -> CGRect {
        (try? boundingBox(for: string.startIndex..<string.endIndex))?.boundingBox ?? .zero
    }
}
