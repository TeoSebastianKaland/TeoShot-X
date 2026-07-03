import Foundation

/// Snapshot of the settings a save needs, taken at capture time so a save
/// in flight is not affected by concurrent settings edits.
public struct SaveOptions: Equatable, Sendable {
    public var directory: URL
    public var template: String
    public var format: ImageFormat
    public var scaling: RetinaScaling

    public init(
        directory: URL,
        template: String,
        format: ImageFormat,
        scaling: RetinaScaling
    ) {
        self.directory = directory
        self.template = template
        self.format = format
        self.scaling = scaling
    }
}

@MainActor
extension SettingsStore {
    public var saveOptions: SaveOptions {
        SaveOptions(
            directory: saveLocation,
            template: fileNamingTemplate,
            format: imageFormat,
            scaling: retinaScaling
        )
    }
}

/// Turns a CaptureResult into a file on disk: renders the name template,
/// dodges collisions with " 2", " 3", … suffixes, and encodes via ImageWriter.
public struct CaptureSaver: Sendable {
    public init() {}

    @discardableResult
    public func save(
        _ result: CaptureResult,
        options: SaveOptions,
        fileManager: FileManager = .default
    ) throws -> URL {
        try fileManager.createDirectory(
            at: options.directory, withIntermediateDirectories: true
        )
        let base = FilenameTemplateRenderer.render(options.template, date: result.capturedAt)
        let url = Self.collisionFreeURL(
            in: options.directory,
            base: base,
            fileExtension: options.format.fileExtension,
            fileManager: fileManager
        )
        try ImageWriter.write(result, scaling: options.scaling, format: options.format, to: url)
        return url
    }

    static func collisionFreeURL(
        in directory: URL,
        base: String,
        fileExtension: String,
        fileManager: FileManager
    ) -> URL {
        func candidate(_ suffix: String) -> URL {
            directory.appendingPathComponent(base + suffix)
                .appendingPathExtension(fileExtension)
        }
        var url = candidate("")
        var counter = 2
        while fileManager.fileExists(atPath: url.path) {
            url = candidate(" \(counter)")
            counter += 1
        }
        return url
    }
}
