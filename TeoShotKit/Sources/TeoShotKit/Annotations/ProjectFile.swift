import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ProjectFileError: Error, Equatable {
    /// Written by a newer TeoShot; refuse rather than silently drop data.
    case unsupportedVersion(Int)
    case corruptManifest
    case missingOriginal
    case corruptOriginal
    case encodingFailed
}

/// The re-editable project format: a `.teoshot` bundle holding the
/// untouched original as PNG plus a versioned JSON manifest of the layer
/// stack and crop. Loading restores full editability — nothing is baked.
public enum ProjectFile {
    public static let currentVersion = 1
    public static let fileExtension = "teoshot"
    public static let contentType = UTType(filenameExtension: fileExtension) ?? .package

    private static let manifestName = "manifest.json"
    private static let originalName = "original.png"

    struct Manifest: Codable {
        var version: Int
        var scale: CGFloat
        var capturedAt: Date
        var kind: CaptureKind
        var annotations: [Annotation]
        var cropRect: CGRect?
    }

    public struct LoadedProject {
        public let document: AnnotationDocument
        public let capturedAt: Date
        public let kind: CaptureKind
    }

    // MARK: Write

    public static func write(
        document: AnnotationDocument,
        capturedAt: Date,
        kind: CaptureKind,
        to url: URL
    ) throws {
        let manifest = Manifest(
            version: currentVersion,
            scale: document.scale,
            capturedAt: capturedAt,
            kind: kind,
            annotations: document.annotations,
            cropRect: document.cropRect
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)

        guard let pngData = pngData(from: document.original) else {
            throw ProjectFileError.encodingFailed
        }
        let bundle = FileWrapper(directoryWithFileWrappers: [
            manifestName: FileWrapper(regularFileWithContents: manifestData),
            originalName: FileWrapper(regularFileWithContents: pngData),
        ])
        try bundle.write(to: url, options: .atomic, originalContentsURL: nil)
    }

    // MARK: Load

    public static func load(from url: URL) throws -> LoadedProject {
        let bundle = try FileWrapper(url: url)
        guard let manifestData = bundle.fileWrappers?[manifestName]?.regularFileContents else {
            throw ProjectFileError.corruptManifest
        }
        // Version check must survive a manifest whose body fails to decode
        // (a future schema): peek the version field alone first.
        struct VersionPeek: Codable { var version: Int }
        guard let peek = try? JSONDecoder().decode(VersionPeek.self, from: manifestData) else {
            throw ProjectFileError.corruptManifest
        }
        guard peek.version <= currentVersion else {
            throw ProjectFileError.unsupportedVersion(peek.version)
        }
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: manifestData) else {
            throw ProjectFileError.corruptManifest
        }

        guard let pngData = bundle.fileWrappers?[originalName]?.regularFileContents else {
            throw ProjectFileError.missingOriginal
        }
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let original = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw ProjectFileError.corruptOriginal
        }

        return LoadedProject(
            document: AnnotationDocument(
                original: original,
                scale: manifest.scale,
                annotations: manifest.annotations,
                cropRect: manifest.cropRect
            ),
            capturedAt: manifest.capturedAt,
            kind: manifest.kind
        )
    }

    private static func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
