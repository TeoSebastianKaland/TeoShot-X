import Foundation

/// Delivers a finished recording to the user's save location by MOVING the
/// temp file — the encoded bytes are already on disk, so no re-encode and
/// no copy. Naming goes through the same template + collision rules as
/// stills; the extension comes from the recording itself.
public struct RecordingSaver: Sendable {
    public init() {}

    @discardableResult
    public func save(
        _ result: RecordingResult,
        options: SaveOptions,
        fileManager: FileManager = .default
    ) throws -> URL {
        try fileManager.createDirectory(
            at: options.directory, withIntermediateDirectories: true
        )
        let base = FilenameTemplateRenderer.render(options.template, date: result.startedAt)
        let url = SaveNaming.collisionFreeURL(
            in: options.directory,
            base: base,
            fileExtension: result.url.pathExtension,
            fileManager: fileManager
        )
        try fileManager.moveItem(at: result.url, to: url)
        return url
    }
}
