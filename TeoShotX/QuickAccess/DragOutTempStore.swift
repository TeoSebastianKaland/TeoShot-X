import AppKit
import OSLog
import TeoShotKit

private let reapLog = Logger(subsystem: "com.teokaland.TeoShotX", category: "drag")

/// Backs drag-out with a REAL file on the pasteboard (not a file promise),
/// so any file-accepting destination — Finder, browsers, terminals — lands
/// the drop. Each drag gets its own UUID slot directory under
/// `TeoShotDragOut/`, so the dropped file keeps the user's rendered filename
/// (not a UUID) and two concurrent drags can never collide.
///
/// Reaping — no permanent leak, no in-flight file yanked from a slow reader:
/// - `scheduleReap` is BEST-EFFORT: it deletes the drag's slot a grace period
///   after the drag ends. It is NOT the correctness guarantee — a receiver may
///   still be reading the file asynchronously past `endedAt`, so the grace
///   window is deliberately long.
/// - `sweep` IS the guarantee. Called at launch and when the overlay panel
///   orders out, it removes only slots older than `reapAgeThreshold`, never
///   blind-empties the dir — a second concurrent drag's just-written file is
///   younger than the gate and is left untouched.
enum DragOutTempStore {
    /// Best-effort delete this long after a drag ends. Comfortably longer than
    /// any receiver's async file read.
    private static let graceSeconds = 30
    /// The guarantee's age gate: sweeps reap only slots older than this. Kept
    /// well above `graceSeconds` so a sweep can never race an in-flight drag.
    static let reapAgeThreshold: TimeInterval = 60

    private static var directory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("TeoShotDragOut", isDirectory: true)
    }

    /// Writes a still into a fresh slot under its rendered filename, returning
    /// the real file URL to drag. Throws if the slot can't be made or the
    /// encode fails — the caller then aborts the drag.
    static func prepareStill(_ result: CaptureResult, options: SaveOptions) throws -> URL {
        let base = FilenameTemplateRenderer.render(options.template, date: result.capturedAt)
        let url = try makeSlot(named: base + "." + options.format.fileExtension)
        try ImageWriter.write(result, scaling: options.scaling, format: options.format, to: url)
        return url
    }

    /// Hardlinks the recording's already-encoded temp `.mp4` into a fresh slot
    /// under its rendered filename — same volume as `temporaryDirectory`, so
    /// no byte copy and the card's own file is untouched. Falls back to the
    /// raw recording URL if the link can't be made; that URL lives outside our
    /// directory, so the reaper leaves it (and the card) alone.
    static func prepareRecording(_ recording: RecordingResult, options: SaveOptions) -> URL {
        let base = FilenameTemplateRenderer.render(options.template, date: recording.startedAt)
        do {
            let url = try makeSlot(named: base + "." + recording.url.pathExtension)
            try FileManager.default.linkItem(at: recording.url, to: url)
            return url
        } catch {
            reapLog.error("drag-out hardlink failed, dragging raw temp: \(error)")
            return recording.url
        }
    }

    /// Best-effort reap of the drag's slot a grace period after the drag
    /// ended. No-op for URLs outside our directory (the recording fallback).
    /// Detached so it outlives the drag-source view that scheduled it.
    static func scheduleReap(_ url: URL) {
        guard let slot = enclosingSlot(of: url) else { return }
        Task.detached {
            try? await Task.sleep(for: .seconds(graceSeconds))
            try? FileManager.default.removeItem(at: slot)
        }
    }

    /// The leak guarantee: removes every slot older than `reapAgeThreshold`.
    /// Age-gated, so an in-flight drag's file is never deleted out from under
    /// a slow receiver. Safe to call anytime; silent if the dir doesn't exist.
    static func sweep(now: Date = Date()) {
        let fm = FileManager.default
        guard let slots = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for slot in slots {
            let created = (try? slot.resourceValues(forKeys: [.creationDateKey]).creationDate)
                ?? .distantPast
            if now.timeIntervalSince(created) > reapAgeThreshold {
                try? fm.removeItem(at: slot)
            }
        }
    }

    /// Creates a fresh UUID slot dir and returns the URL for `name` inside it.
    private static func makeSlot(named name: String) throws -> URL {
        let slot = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
        return slot.appendingPathComponent(name)
    }

    /// The slot enclosing `url`, or nil if `url` isn't one of ours — i.e. its
    /// grandparent is our directory (`directory/<UUID>/<name>`).
    private static func enclosingSlot(of url: URL) -> URL? {
        let slot = url.deletingLastPathComponent()
        let parent = slot.deletingLastPathComponent()
        guard parent.standardizedFileURL.path == directory.standardizedFileURL.path else {
            return nil
        }
        return slot
    }
}
