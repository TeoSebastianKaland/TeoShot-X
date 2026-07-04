import CoreGraphics
import Foundation
import Testing
@testable import TeoShotKit

@MainActor
struct EditorSessionTests {
    private func makeSession() -> EditorSession {
        EditorSession(result: makeTestResult(kind: .area, scale: 2))
    }

    @Test func undoRedoRouteToHistory() {
        let session = makeSession()
        #expect(!session.canUndo)

        session.perform { $0.add(.line(LineAnnotation(start: .zero, end: CGPoint(x: 5, y: 5)))) }
        #expect(session.canUndo)
        #expect(session.document.annotations.count == 1)

        session.undo()
        #expect(session.document.annotations.isEmpty)
        #expect(session.canRedo)

        session.redo()
        #expect(session.document.annotations.count == 1)
    }

    @Test func flattenedPreservesCaptureIdentityAndScale() throws {
        let source = makeTestResult(kind: .area, scale: 2)
        let session = EditorSession(result: source)

        let flattened = try #require(session.flattened())

        #expect(flattened.scale == 2)
        #expect(flattened.kind == .area)
        #expect(flattened.capturedAt == source.capturedAt)
        #expect(flattened.image.width == source.image.width)
        #expect(flattened.image.height == source.image.height)
        #expect(flattened.image !== source.image) // a new bitmap, not the original
    }

    @Test func flattenedHonorsCrop() throws {
        let session = EditorSession(result: makeTestResult(kind: .fullscreen, scale: 2))
        // Source test image is 4x2 px @2x = 2x1 pt.
        session.perform { $0.setCrop(CGRect(x: 0, y: 0, width: 1, height: 1)) }

        let flattened = try #require(session.flattened())

        #expect(flattened.image.width == 2)
        #expect(flattened.image.height == 2)
    }
}
