import Foundation
import Testing
@testable import TeoShotKit

struct CaptureSaverTests {
    private let fm = FileManager.default

    private func tempDirectory() -> URL {
        fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func options(in directory: URL, format: ImageFormat = .png) -> SaveOptions {
        SaveOptions(
            directory: directory,
            template: "Shot %Y-%m-%d",
            format: format,
            scaling: .native
        )
    }

    @Test func savesRenderedTemplateNameWithFormatExtension() throws {
        let dir = tempDirectory()
        defer { try? fm.removeItem(at: dir) }
        let result = makeTestResult()

        let url = try CaptureSaver().save(result, options: options(in: dir))

        let expectedBase = FilenameTemplateRenderer.render("Shot %Y-%m-%d", date: result.capturedAt)
        #expect(url.lastPathComponent == expectedBase + ".png")
        #expect(fm.fileExists(atPath: url.path))
    }

    @Test func collisionsGetNumericSuffixes() throws {
        let dir = tempDirectory()
        defer { try? fm.removeItem(at: dir) }
        let result = makeTestResult()
        let saver = CaptureSaver()

        let first = try saver.save(result, options: options(in: dir))
        let second = try saver.save(result, options: options(in: dir))
        let third = try saver.save(result, options: options(in: dir))

        let base = first.deletingPathExtension().lastPathComponent
        #expect(second.lastPathComponent == base + " 2.png")
        #expect(third.lastPathComponent == base + " 3.png")
        #expect(Set([first, second, third].map(\.path)).count == 3)
    }

    @Test func suffixCountsPerExtensionNotPerBaseName() throws {
        let dir = tempDirectory()
        defer { try? fm.removeItem(at: dir) }
        let result = makeTestResult()
        let saver = CaptureSaver()

        let png = try saver.save(result, options: options(in: dir, format: .png))
        let jpeg = try saver.save(result, options: options(in: dir, format: .jpeg))

        // Same base name, different extension: no collision, no suffix.
        #expect(png.deletingPathExtension().lastPathComponent
            == jpeg.deletingPathExtension().lastPathComponent)
    }

    @Test func createsAMissingSaveDirectory() throws {
        let dir = tempDirectory().appendingPathComponent("nested/captures", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        #expect(!fm.fileExists(atPath: dir.path))

        let url = try CaptureSaver().save(makeTestResult(), options: options(in: dir))

        #expect(fm.fileExists(atPath: url.path))
    }
}
