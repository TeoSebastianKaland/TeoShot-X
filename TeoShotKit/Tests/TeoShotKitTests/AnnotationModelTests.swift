import CoreGraphics
import Foundation
import Testing
@testable import TeoShotKit

// MARK: - Fixtures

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

private func makeDocument(width: Int = 100, height: Int = 60, scale: CGFloat = 1) -> AnnotationDocument {
    AnnotationDocument(original: whiteImage(width: width, height: height), scale: scale)
}

private func allAnnotationKinds() -> [Annotation] {
    [
        .arrow(ArrowAnnotation(start: CGPoint(x: 1, y: 2), end: CGPoint(x: 30, y: 40))),
        .line(LineAnnotation(start: CGPoint(x: 0, y: 0), end: CGPoint(x: 9, y: 9), lineWidth: 2)),
        .rectangle(RectangleAnnotation(rect: CGRect(x: 5, y: 5, width: 20, height: 10),
                                       fill: AnnotationColor(red: 0, green: 0.5, blue: 1, alpha: 0.4))),
        .ellipse(EllipseAnnotation(rect: CGRect(x: 2, y: 3, width: 8, height: 8))),
        .freehand(FreehandAnnotation(points: [CGPoint(x: 1, y: 1), CGPoint(x: 2, y: 3), CGPoint(x: 4, y: 2)])),
        .highlighter(HighlighterAnnotation(points: [CGPoint(x: 0, y: 5), CGPoint(x: 40, y: 5)])),
        .text(TextAnnotation(text: "Hållo — ✓ \"quotes\"", origin: CGPoint(x: 10, y: 10), fontSize: 21)),
        .counter(CounterAnnotation(center: CGPoint(x: 15, y: 15), number: 3)),
        .blur(BlurAnnotation(rect: CGRect(x: 0, y: 0, width: 10, height: 10), radius: 9)),
        .pixelate(PixelateAnnotation(rect: CGRect(x: 4, y: 4, width: 12, height: 12), blockSize: 6)),
    ]
}

// MARK: - Codable

struct AnnotationCodableTests {
    @Test func everyAnnotationKindRoundTripsThroughJSON() throws {
        for annotation in allAnnotationKinds() {
            let data = try JSONEncoder().encode(annotation)
            let decoded = try JSONDecoder().decode(Annotation.self, from: data)
            #expect(decoded == annotation)
            #expect(decoded.id == annotation.id)
        }
    }

    @Test func annotationArrayPreservesOrderThroughJSON() throws {
        let annotations = allAnnotationKinds()
        let data = try JSONEncoder().encode(annotations)
        let decoded = try JSONDecoder().decode([Annotation].self, from: data)
        #expect(decoded == annotations)
    }
}

// MARK: - Document mutations

struct AnnotationDocumentTests {
    @Test func addAppendsInOrder() {
        var document = makeDocument()
        let kinds = allAnnotationKinds()
        for annotation in kinds {
            document.add(annotation)
        }
        #expect(document.annotations == kinds)
    }

    @Test func updateReplacesMatchingIDOnly() {
        var document = makeDocument()
        var line = LineAnnotation(start: .zero, end: CGPoint(x: 5, y: 5))
        document.add(.line(line))
        document.add(.text(TextAnnotation(text: "hi", origin: .zero)))

        line.end = CGPoint(x: 50, y: 50)
        document.update(.line(line))

        #expect(document.annotations[0] == .line(line))
        #expect(document.annotations.count == 2)
    }

    @Test func updateWithUnknownIDIsANoOp() {
        var document = makeDocument()
        document.add(.line(LineAnnotation(start: .zero, end: .zero)))
        let before = document

        document.update(.line(LineAnnotation(start: .zero, end: CGPoint(x: 9, y: 9))))

        #expect(document == before)
    }

    @Test func removeDeletesById() {
        var document = makeDocument()
        let line = LineAnnotation(start: .zero, end: CGPoint(x: 5, y: 5))
        document.add(.line(line))
        document.remove(id: line.id)
        #expect(document.annotations.isEmpty)
    }

    @Test func moveReordersLayers() {
        var document = makeDocument()
        let a = LineAnnotation(start: .zero, end: CGPoint(x: 1, y: 1))
        let b = RectangleAnnotation(rect: CGRect(x: 0, y: 0, width: 5, height: 5))
        let c = TextAnnotation(text: "top", origin: .zero)
        document.add(.line(a))
        document.add(.rectangle(b))
        document.add(.text(c))

        document.move(id: c.id, toIndex: 0)

        #expect(document.annotations.map(\.id) == [c.id, a.id, b.id])
    }

    @Test func countersAutoNumberSequentially() {
        var document = makeDocument()
        let first = document.addCounter(at: CGPoint(x: 1, y: 1))
        let second = document.addCounter(at: CGPoint(x: 2, y: 2))
        let third = document.addCounter(at: CGPoint(x: 3, y: 3))
        #expect([first.number, second.number, third.number] == [1, 2, 3] as [Int])
    }

    @Test func removingACounterRenumbersTheRest() {
        var document = makeDocument()
        _ = document.addCounter(at: CGPoint(x: 1, y: 1))
        let second = document.addCounter(at: CGPoint(x: 2, y: 2))
        let third = document.addCounter(at: CGPoint(x: 3, y: 3))

        document.remove(id: second.id)

        #expect(document.counters().map(\.number) == [1, 2])
        // The old #3 became #2; a new counter continues from the compacted end.
        #expect(document.counters().last?.id == third.id)
        #expect(document.addCounter(at: .zero).number == 3)
    }

    @Test func cropClampsToDocumentBounds() {
        var document = makeDocument(width: 100, height: 60)
        document.setCrop(CGRect(x: -10, y: 20, width: 200, height: 100))
        #expect(document.cropRect == CGRect(x: 0, y: 20, width: 100, height: 40))
    }

    @Test func cropClearsWithNilOrEmptyIntersection() {
        var document = makeDocument(width: 100, height: 60)
        document.setCrop(CGRect(x: 10, y: 10, width: 50, height: 30))
        document.setCrop(nil)
        #expect(document.cropRect == nil)

        document.setCrop(CGRect(x: 500, y: 500, width: 10, height: 10))
        #expect(document.cropRect == nil)
    }

    @Test func cropIsStateNotPixels() {
        var document = makeDocument(width: 100, height: 60)
        let bytesBefore = document.original.dataProvider?.data as Data?
        document.setCrop(CGRect(x: 10, y: 10, width: 20, height: 20))
        document.setCrop(nil)
        #expect(document.original.dataProvider?.data as Data? == bytesBefore)
        #expect(document.pointSize == CGSize(width: 100, height: 60))
    }
}

// MARK: - History

struct DocumentHistoryTests {
    private func makeHistory() -> DocumentHistory {
        DocumentHistory(document: makeDocument())
    }

    @Test func everyMutationKindUndoesAndRedoes() {
        let seedLine = LineAnnotation(start: .zero, end: CGPoint(x: 5, y: 5))
        let mutations: [(String, (inout AnnotationDocument) -> Void)] = [
            ("add", { $0.add(.line(LineAnnotation(start: .zero, end: CGPoint(x: 1, y: 1)))) }),
            ("addCounter", { $0.addCounter(at: CGPoint(x: 3, y: 3)) }),
            ("update", { document in
                var updated = seedLine
                updated.lineWidth = 20
                document.update(.line(updated))
            }),
            ("remove", { $0.remove(id: seedLine.id) }),
            ("move", { $0.move(id: seedLine.id, toIndex: 1) }),
            ("setCrop", { $0.setCrop(CGRect(x: 1, y: 1, width: 10, height: 10)) }),
        ]

        for (name, mutation) in mutations {
            var history = makeHistory()
            history.perform { $0.add(.line(seedLine)) }
            history.perform { $0.add(.rectangle(RectangleAnnotation(rect: CGRect(x: 0, y: 0, width: 4, height: 4)))) }
            let before = history.document

            history.perform(mutation)
            let after = history.document
            #expect(after != before, "mutation \(name) should change the document")

            history.undo()
            #expect(history.document == before, "undo of \(name) must restore the prior state")
            history.redo()
            #expect(history.document == after, "redo of \(name) must reapply")
        }
    }

    @Test func undoRestoresCounterNumberingCascade() {
        var history = makeHistory()
        var secondID = UUID()
        history.perform { _ = $0.addCounter(at: CGPoint(x: 1, y: 1)) }
        history.perform { secondID = $0.addCounter(at: CGPoint(x: 2, y: 2)).id }
        history.perform { _ = $0.addCounter(at: CGPoint(x: 3, y: 3)) }

        history.perform { $0.remove(id: secondID) }
        #expect(history.document.counters().map(\.number) == [1, 2])

        history.undo()
        #expect(history.document.counters().map(\.number) == [1, 2, 3])
        #expect(history.document.counters()[1].id == secondID)
    }

    @Test func newMutationClearsRedo() {
        var history = makeHistory()
        history.perform { $0.setCrop(CGRect(x: 0, y: 0, width: 10, height: 10)) }
        history.undo()
        #expect(history.canRedo)

        history.perform { $0.setCrop(CGRect(x: 5, y: 5, width: 10, height: 10)) }
        #expect(!history.canRedo)
    }

    @Test func noOpMutationRecordsNothing() {
        var history = makeHistory()
        history.perform { $0.remove(id: UUID()) } // nothing to remove
        history.perform { _ in }
        #expect(!history.canUndo)
    }

    @Test func undoChainWalksBackToInitialState() {
        var history = makeHistory()
        let initial = history.document
        history.perform { $0.add(.line(LineAnnotation(start: .zero, end: CGPoint(x: 1, y: 1)))) }
        history.perform { $0.setCrop(CGRect(x: 0, y: 0, width: 20, height: 20)) }
        history.perform { _ = $0.addCounter(at: .zero) }

        history.undo()
        history.undo()
        history.undo()

        #expect(history.document == initial)
        #expect(!history.canUndo)
        #expect(history.canRedo)
    }
}
