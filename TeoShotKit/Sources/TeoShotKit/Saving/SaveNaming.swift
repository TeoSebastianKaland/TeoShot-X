import Foundation

/// Shared destination-naming logic: stills and recordings both render the
/// user's template and dodge collisions the same way.
public enum SaveNaming {
    public static func collisionFreeURL(
        in directory: URL,
        base: String,
        fileExtension: String,
        fileManager: FileManager = .default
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
