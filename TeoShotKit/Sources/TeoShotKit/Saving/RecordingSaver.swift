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
        try save(movieAt: result.url, startedAt: result.startedAt,
                 options: options, fileManager: fileManager)
    }

    /// URL-based variant for derived movies (a trimmed export) that carry
    /// the original recording's start date for naming.
    @discardableResult
    public func save(
        movieAt movieURL: URL,
        startedAt: Date,
        options: SaveOptions,
        fileManager: FileManager = .default
    ) throws -> URL {
        try fileManager.createDirectory(
            at: options.directory, withIntermediateDirectories: true
        )
        let base = FilenameTemplateRenderer.render(options.template, date: startedAt)
        let url = SaveNaming.collisionFreeURL(
            in: options.directory,
            base: base,
            fileExtension: movieURL.pathExtension,
            fileManager: fileManager
        )
        try fileManager.moveItem(at: movieURL, to: url)
        return url
    }
}
