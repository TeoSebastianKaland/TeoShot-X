import CoreGraphics
import Foundation
import Testing
@testable import TeoShotKit

struct ProjectFileTests {
    private func redImage(width: Int = 40, height: Int = 24) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ProjectFile.fileExtension)
    }

    private func fullDocument() -> AnnotationDocument {
        var document = AnnotationDocument(original: redImage(), scale: 2)
        document.add(.arrow(ArrowAnnotation(start: CGPoint(x: 1, y: 1), end: CGPoint(x: 9, y: 7))))
        document.add(.text(TextAnnotation(text: "hê“llo”", origin: CGPoint(x: 3, y: 3), fontSize: 21)))
        document.add(.highlighter(HighlighterAnnotation(points: [CGPoint(x: 0, y: 5), CGPoint(x: 12, y: 5)])))
        document.add(.highlighter(HighlighterAnnotation(
            points: [CGPoint(x: 1, y: 8), CGPoint(x: 14, y: 8)],
            snappedRects: [CGRect(x: 0, y: 6, width: 16, height: 5)]
        )))
        _ = document.addCounter(at: CGPoint(x: 6, y: 6))
        document.add(.blur(BlurAnnotation(rect: CGRect(x: 2, y: 2, width: 6, height: 4), radius: 8)))
        document.setCrop(CGRect(x: 1, y: 1, width: 15, height: 8))
        return document
    }

    @Test func projectRoundTripsEverything() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let document = fullDocument()
        let capturedAt = Date(timeIntervalSince1970: 1_770_000_000)

        try ProjectFile.write(document: document, capturedAt: capturedAt, kind: .window, to: url)
        let loaded = try ProjectFile.load(from: url)

        #expect(loaded.document.annotations == document.annotations)
        #expect(loaded.document.cropRect == document.cropRect)
        #expect(loaded.document.scale == 2)
        #expect(loaded.capturedAt == capturedAt)
        #expect(loaded.kind == .window)
        #expect(loaded.document.original.width == 40)
        #expect(loaded.document.original.height == 24)
    }

    @Test func reopenedProjectIsFullyEditable() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try ProjectFile.write(
            document: fullDocument(), capturedAt: Date(), kind: .area, to: url
        )

        let loaded = try ProjectFile.load(from: url)
        var history = DocumentHistory(document: loaded.document)

        // Un-crop: the full original is still there, not baked pixels.
        history.perform { $0.setCrop(nil) }
        #expect(history.document.cropRect == nil)
        #expect(history.document.pointSize == CGSize(width: 20, height: 12))

        // Existing annotations remain live: move the arrow, renumber counters.
        let arrowID = history.document.annotations.first!.id
        history.perform { document in
            let moved = AnnotationGeometry.translated(
                document.annotation(id: arrowID)!, by: CGSize(width: 4, height: 4)
            )
            document.update(moved)
        }
        guard case .arrow(let arrow)? = history.document.annotation(id: arrowID) else {
            Issue.record("arrow lost"); return
        }
        #expect(arrow.start == CGPoint(x: 5, y: 5))

        // And it still renders.
        #expect(AnnotationRenderer.render(history.document) != nil)
    }

    @Test func forwardVersionIsRejectedNotMangled() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        // A "future" manifest whose schema we can't fully decode.
        let futureManifest = #"{"version": 99, "somethingNew": {"unknown": true}}"#
        let bundle = FileWrapper(directoryWithFileWrappers: [
            "manifest.json": FileWrapper(regularFileWithContents: Data(futureManifest.utf8)),
            "original.png": FileWrapper(regularFileWithContents: Data([0x89, 0x50])),
        ])
        try bundle.write(to: url, options: .atomic, originalContentsURL: nil)

        #expect(throws: ProjectFileError.unsupportedVersion(99)) {
            _ = try ProjectFile.load(from: url)
        }
    }

    @Test func corruptManifestAndOriginalFailCleanly() throws {
        // Garbage manifest.
        let url1 = tempURL()
        defer { try? FileManager.default.removeItem(at: url1) }
        try FileWrapper(directoryWithFileWrappers: [
            "manifest.json": FileWrapper(regularFileWithContents: Data("not json".utf8)),
        ]).write(to: url1, options: .atomic, originalContentsURL: nil)
        #expect(throws: ProjectFileError.corruptManifest) {
            _ = try ProjectFile.load(from: url1)
        }

        // Valid manifest, missing PNG.
        let url2 = tempURL()
        defer { try? FileManager.default.removeItem(at: url2) }
        let manifest = #"{"version":1,"scale":2,"capturedAt":0,"kind":"area","annotations":[]}"#
        try FileWrapper(directoryWithFileWrappers: [
            "manifest.json": FileWrapper(regularFileWithContents: Data(manifest.utf8)),
        ]).write(to: url2, options: .atomic, originalContentsURL: nil)
        #expect(throws: ProjectFileError.missingOriginal) {
            _ = try ProjectFile.load(from: url2)
        }

        // Valid manifest, garbage PNG.
        let url3 = tempURL()
        defer { try? FileManager.default.removeItem(at: url3) }
        try FileWrapper(directoryWithFileWrappers: [
            "manifest.json": FileWrapper(regularFileWithContents: Data(manifest.utf8)),
            "original.png": FileWrapper(regularFileWithContents: Data("PNG? no".utf8)),
        ]).write(to: url3, options: .atomic, originalContentsURL: nil)
        #expect(throws: ProjectFileError.corruptOriginal) {
            _ = try ProjectFile.load(from: url3)
        }
    }

    @Test @MainActor func sessionSavesAndReopensProject() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let session = EditorSession(result: makeTestResult(kind: .fullscreen, scale: 2))
        session.perform { $0.add(.line(LineAnnotation(start: .zero, end: CGPoint(x: 1, y: 1)))) }
        session.perform { $0.setCrop(CGRect(x: 0, y: 0, width: 1, height: 1)) }

        try session.saveProject(to: url)
        let reopened = EditorSession(project: try ProjectFile.load(from: url))

        #expect(reopened.document.annotations == session.document.annotations)
        #expect(reopened.document.cropRect == session.document.cropRect)
        #expect(reopened.capturedAt == session.capturedAt)
        #expect(reopened.sourceKind == .fullscreen)
        #expect(!reopened.canUndo) // fresh history over the loaded state
    }
}
