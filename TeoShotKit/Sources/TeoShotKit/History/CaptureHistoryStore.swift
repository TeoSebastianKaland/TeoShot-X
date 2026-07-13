import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

/// What kind of thing a history record remembers.
public enum HistoryItemKind: String, Codable, CaseIterable, Sendable {
    case area, window, fullscreen, scrolling, recording

    public init(captureKind: CaptureKind) {
        switch captureKind {
        case .area: self = .area
        case .window: self = .window
        case .fullscreen: self = .fullscreen
        case .scrolling: self = .scrolling
        }
    }

    /// Stills vs recordings — the browse filter's axis.
    public var isStill: Bool { self != .recording }

    /// The inverse of `init(captureKind:)`: stills map back 1:1 so a
    /// history record can rebuild a CaptureResult; recordings have no
    /// capture kind (and no editor).
    public var captureKind: CaptureKind? {
        switch self {
        case .area: .area
        case .window: .window
        case .fullscreen: .fullscreen
        case .scrolling: .scrolling
        case .recording: nil
        }
    }
}

/// How the capture left the Quick Access stack.
public enum CaptureDisposition: Equatable, Sendable {
    case pending
    case saved(URL)
    case copied
    case dismissed
    case pinned
    case annotated
}

/// How long history records live. Retention deletes records, their
/// thumbnails, and any HISTORY-OWNED full image — files the user saved
/// belong to the user and are never touched.
public enum HistoryRetention: String, Codable, CaseIterable, Sendable {
    case off, oneDay, oneWeek, oneMonth

    public var interval: TimeInterval? {
        switch self {
        case .off: nil
        case .oneDay: 86_400
        case .oneWeek: 7 * 86_400
        case .oneMonth: 30 * 86_400
        }
    }
}

/// One remembered capture: metadata plus a small JPEG thumbnail in the
/// store — the full bitmap never lives in SwiftData. Editable history adds
/// a full-image PNG ON DISK (the store's images directory, path derived
/// from `recordID`), tracked here only by its byte count. Saved captures
/// don't keep that copy — the user's file is the master. A record whose
/// full image was evicted (or never existed) is reveal-only; it is never
/// resurrected from the thumbnail.
@Model
public final class CaptureHistoryRecord {
    @Attribute(.unique) public var recordID: UUID
    public var kindRaw: String
    public var capturedAt: Date
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// Recordings only.
    public var duration: TimeInterval?
    public var dispositionRaw: String
    public var savedPath: String?
    @Attribute(.externalStorage) public var thumbnail: Data?
    /// Byte size of the history-owned full image at the store's
    /// `fullImageURL(for: recordID)`; nil = no full image (legacy record,
    /// evicted, saved-deduped, or the write failed). Presence flag and
    /// budget-size cache in one.
    public var fullImageBytes: Int?

    init(
        recordID: UUID,
        kind: HistoryItemKind,
        capturedAt: Date,
        pixelWidth: Int,
        pixelHeight: Int,
        duration: TimeInterval?,
        thumbnail: Data?
    ) {
        self.recordID = recordID
        kindRaw = kind.rawValue
        self.capturedAt = capturedAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.duration = duration
        dispositionRaw = "pending"
        savedPath = nil
        self.thumbnail = thumbnail
        fullImageBytes = nil
    }

    public var kind: HistoryItemKind {
        HistoryItemKind(rawValue: kindRaw) ?? .area
    }

    public var disposition: CaptureDisposition {
        switch dispositionRaw {
        case "saved":
            if let savedPath { return .saved(URL(fileURLWithPath: savedPath)) }
            return .pending
        case "copied": return .copied
        case "dismissed": return .dismissed
        case "pinned": return .pinned
        case "annotated": return .annotated
        default: return .pending
        }
    }
}

public enum HistoryStoreError: Error {
    case containerUnavailable
}

/// The durable capture ledger, SwiftData-backed and isolated in the kit.
/// Records are inserted at delivery (pending) and resolved as the Quick
/// Access card leaves the stack. Pruning runs at BOTH explicit triggers —
/// app launch (`pruneExpired`) and every insert (`record`) — and is
/// two-pass: time retention first, then the full-image disk budget.
@MainActor
public final class CaptureHistoryStore {
    /// Hard cap for stored thumbnails.
    public static let thumbnailByteCap = 40 * 1024

    /// Default disk budget for history-owned full images.
    public static let defaultFullImageBudgetBytes = 500 * 1024 * 1024

    /// Posted (main actor, no payload, object = the store) after any
    /// mutation that actually changed the ledger — insert, disposition
    /// update, delete, or a prune that removed something. No-op calls
    /// (missing id, nothing expired) stay silent. Live UI subscribes to
    /// this instead of reaching into SwiftData.
    public static let didChangeNotification =
        Notification.Name("CaptureHistoryStore.didChange")

    /// Synced from settings by the app layer.
    public var retention: HistoryRetention = .oneWeek

    /// Total disk budget for history-owned full images; the budget prune
    /// pass evicts oldest-first past this. Synced from settings by the app
    /// layer, like `retention`.
    public var fullImageBudgetBytes: Int = CaptureHistoryStore.defaultFullImageBudgetBytes

    private let container: ModelContainer
    private let context: ModelContext
    /// Where history-owned full images live; file names are derived from
    /// record IDs (`fullImageURL(for:)`), never stored in records.
    private let imagesDirectory: URL
    /// In-flight detached full-image writes, keyed by record ID. Each task
    /// removes itself on completion.
    private var pendingFullImageWrites: [UUID: Task<Void, Never>] = [:]

    /// On-disk store at `url` (Application Support by default), or fully
    /// in-memory for tests. Full images go to `imagesDirectory`, defaulting
    /// to `HistoryImages/` next to the store file (a fresh temp dir for an
    /// in-memory store).
    public init(inMemory: Bool = false, url: URL? = nil, imagesDirectory: URL? = nil) throws {
        let configuration: ModelConfiguration
        var defaultImagesDirectory: URL
        if inMemory {
            configuration = ModelConfiguration(isStoredInMemoryOnly: true)
            defaultImagesDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("TeoShotXHistoryImages-\(UUID().uuidString)", isDirectory: true)
        } else {
            let storeURL = url ?? Self.defaultStoreURL()
            try FileManager.default.createDirectory(
                at: storeURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            configuration = ModelConfiguration(url: storeURL)
            defaultImagesDirectory = storeURL.deletingLastPathComponent()
                .appendingPathComponent("HistoryImages", isDirectory: true)
        }
        self.imagesDirectory = imagesDirectory ?? defaultImagesDirectory
        container = try ModelContainer(
            for: CaptureHistoryRecord.self,
            configurations: configuration
        )
        context = ModelContext(container)
        context.autosaveEnabled = false
    }

    /// Where `id`'s history-owned full image lives (whether or not one
    /// exists — `fullImageBytes` is the presence flag).
    public func fullImageURL(for id: UUID) -> URL {
        imagesDirectory
            .appendingPathComponent(id.uuidString)
            .appendingPathExtension("png")
    }

    public static func defaultStoreURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("TeoShotX", isDirectory: true)
            .appendingPathComponent("History.store")
    }

    // MARK: - Recording

    /// Remembers a capture at delivery. Prunes first — the insert trigger.
    /// `fullImage` (stills only) becomes the record's editable master: a
    /// PNG written DETACHED off-main after this returns, so delivery is
    /// never delayed; `fullImageBytes` lands when the write completes, and
    /// a failed write degrades the record to thumbnail-only.
    @discardableResult
    public func record(
        kind: HistoryItemKind,
        capturedAt: Date,
        pixelWidth: Int,
        pixelHeight: Int,
        duration: TimeInterval? = nil,
        thumbnailSource: CGImage? = nil,
        fullImage: CaptureResult? = nil,
        now: Date = Date()
    ) -> UUID {
        pruneExpired(now: now)
        let id = UUID()
        let record = CaptureHistoryRecord(
            recordID: id,
            kind: kind,
            capturedAt: capturedAt,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            duration: duration,
            thumbnail: thumbnailSource.flatMap {
                HistoryThumbnail.jpegData(from: $0, byteCap: Self.thumbnailByteCap)
            }
        )
        context.insert(record)
        try? context.save()
        postDidChange()
        if let fullImage, kind.isStill {
            scheduleFullImageWrite(fullImage, for: id)
        }
        return id
    }

    /// Kicks the detached encode+write of `id`'s full-image master. The
    /// disk work never touches the main actor; the byte count (or failure)
    /// is recorded back here via `finishFullImageWrite`.
    private func scheduleFullImageWrite(_ source: CaptureResult, for id: UUID) {
        let url = fullImageURL(for: id)
        let directory = imagesDirectory
        pendingFullImageWrites[id] = Task { [weak self] in
            let bytes: Int? = await Task.detached(priority: .utility) {
                do {
                    try FileManager.default.createDirectory(
                        at: directory, withIntermediateDirectories: true
                    )
                    try ImageWriter.write(source, scaling: .native, format: .png, to: url)
                    if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        return size
                    }
                    throw CocoaError(.fileReadUnknown)
                } catch {
                    // Failure leaves no partial file behind.
                    try? FileManager.default.removeItem(at: url)
                    return nil
                }
            }.value
            guard let self else {
                try? FileManager.default.removeItem(at: url)
                return
            }
            self.finishFullImageWrite(id: id, url: url, bytes: bytes)
        }
    }

    /// Lands a completed full-image write. A nil byte count is a failed
    /// write: the record simply stays thumbnail-only. A record that was
    /// deleted or resolved `.saved` while the write was in flight no longer
    /// wants the copy — the just-written file is removed instead.
    private func finishFullImageWrite(id: UUID, url: URL, bytes: Int?) {
        pendingFullImageWrites[id] = nil
        guard let bytes else { return }
        guard let record = fetch(id: id), record.dispositionRaw != "saved" else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        record.fullImageBytes = bytes
        _ = enforceBudget()
        try? context.save()
        postDidChange()
    }

    /// Awaits every in-flight full-image write — the deterministic flush
    /// point for tests (and shutdown). Writes scheduled while waiting are
    /// awaited too.
    public func waitForPendingFullImageWrites() async {
        while let task = pendingFullImageWrites.values.first {
            await task.value
        }
    }

    public func updateDisposition(id: UUID, _ disposition: CaptureDisposition) {
        guard let record = fetch(id: id) else { return }
        switch disposition {
        case .pending:
            record.dispositionRaw = "pending"
            record.savedPath = nil
        case .saved(let url):
            record.dispositionRaw = "saved"
            record.savedPath = url.path
            // Dedupe: the user's file is now the master, so the history-
            // owned copy is redundant. A write still in flight is caught at
            // completion instead (finishFullImageWrite re-checks).
            removeFullImageFile(of: record)
            record.fullImageBytes = nil
        case .copied: record.dispositionRaw = "copied"
        case .dismissed: record.dispositionRaw = "dismissed"
        case .pinned: record.dispositionRaw = "pinned"
        case .annotated: record.dispositionRaw = "annotated"
        }
        try? context.save()
        postDidChange()
    }

    // MARK: - Querying

    /// Newest first; optionally only stills or only recordings.
    public func records(stillsOnly: Bool? = nil) -> [CaptureHistoryRecord] {
        var descriptor = FetchDescriptor<CaptureHistoryRecord>(
            sortBy: [SortDescriptor(\.capturedAt, order: .reverse)]
        )
        if let stillsOnly {
            let recordingRaw = HistoryItemKind.recording.rawValue
            descriptor.predicate = stillsOnly
                ? #Predicate { $0.kindRaw != recordingRaw }
                : #Predicate { $0.kindRaw == recordingRaw }
        }
        return (try? context.fetch(descriptor)) ?? []
    }

    public func delete(id: UUID) {
        guard let record = fetch(id: id) else { return }
        removeFullImageFile(of: record)
        context.delete(record)
        try? context.save()
        postDidChange()
    }

    // MARK: - Retention + disk budget

    /// The launch trigger (the insert trigger calls this too). Two passes:
    /// time retention deletes expired records with their thumbnails and
    /// history-owned full images; the budget pass then evicts the oldest
    /// full images until the disk budget holds. Files at `savedPath` are
    /// the user's and are deliberately untouched by both. One didChange
    /// post if anything changed.
    public func pruneExpired(now: Date = Date()) {
        let expired = pruneTimeExpired(now: now)
        let evicted = enforceBudget()
        guard expired || evicted else { return }
        try? context.save()
        postDidChange()
    }

    /// Time pass: S3's retention logic, extended to take each expired
    /// record's history-owned image file with it. Mutates without saving;
    /// returns whether anything was deleted.
    private func pruneTimeExpired(now: Date) -> Bool {
        guard let interval = retention.interval else { return false }
        let cutoff = now.addingTimeInterval(-interval)
        let descriptor = FetchDescriptor<CaptureHistoryRecord>(
            predicate: #Predicate { $0.capturedAt < cutoff }
        )
        guard let expired = try? context.fetch(descriptor), !expired.isEmpty else { return false }
        for record in expired {
            removeFullImageFile(of: record)
            context.delete(record)
        }
        return true
    }

    /// Budget pass: while total full-image bytes exceed the budget, evict
    /// the OLDEST full image — delete the file, nil the byte count. The
    /// record and its thumbnail survive; that cell reverts to reveal-only
    /// (the S4b honesty rule). Mutates without saving; returns whether
    /// anything was evicted.
    private func enforceBudget() -> Bool {
        let descriptor = FetchDescriptor<CaptureHistoryRecord>(
            predicate: #Predicate { $0.fullImageBytes != nil },
            sortBy: [SortDescriptor(\.capturedAt, order: .forward)]
        )
        guard let holders = try? context.fetch(descriptor) else { return false }
        var total = holders.reduce(0) { $0 + ($1.fullImageBytes ?? 0) }
        guard total > fullImageBudgetBytes else { return false }
        for record in holders {
            guard total > fullImageBudgetBytes else { break }
            total -= record.fullImageBytes ?? 0
            removeFullImageFile(of: record)
            record.fullImageBytes = nil
        }
        return true
    }

    /// Actual bytes on disk in the images directory — the honest figure
    /// for a settings readout (the budget pass sums record byte counts
    /// instead, which misses in-flight writes and orphans). Nonisolated —
    /// it only touches the immutable directory URL — so callers can
    /// measure off the main actor.
    nonisolated public func measureFullImageDiskUsageBytes() -> Int {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: imagesDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        return files.reduce(0) { total, file in
            total + ((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// Launch-time crash-safety sweep (mirrors DragOutTempStore.sweep):
    /// removes files in the images directory no record references — e.g. a
    /// write that landed after its record died mid-flight, or a crash
    /// between the file write and the byte-count save.
    public func sweepOrphanedImages() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: imagesDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }
        let live = Set(records().map(\.recordID))
        for file in files {
            let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent)
            if id.map({ !live.contains($0) }) ?? true {
                try? fm.removeItem(at: file)
            }
        }
    }

    private func removeFullImageFile(of record: CaptureHistoryRecord) {
        try? FileManager.default.removeItem(at: fullImageURL(for: record.recordID))
    }

    private func postDidChange() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private func fetch(id: UUID) -> CaptureHistoryRecord? {
        var descriptor = FetchDescriptor<CaptureHistoryRecord>(
            predicate: #Predicate { $0.recordID == id }
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }
}

/// Thumbnail pipeline: downscale to a preview size, encode JPEG, and walk
/// quality down until the byte cap holds. Pure and separately testable.
public enum HistoryThumbnail {
    public static func jpegData(
        from image: CGImage, byteCap: Int, maxDimension: Int = 320
    ) -> Data? {
        let scaled = downscale(image, maxDimension: maxDimension) ?? image
        var quality = 0.7
        while quality >= 0.2 {
            if let data = encodeJPEG(scaled, quality: quality), data.count <= byteCap {
                return data
            }
            quality -= 0.15
        }
        // Last resort: quarter-size at minimum quality.
        if let tiny = downscale(image, maxDimension: maxDimension / 2),
           let data = encodeJPEG(tiny, quality: 0.2), data.count <= byteCap {
            return data
        }
        return nil
    }

    private static func downscale(_ image: CGImage, maxDimension: Int) -> CGImage? {
        let scale = min(
            1,
            Double(maxDimension) / Double(image.width),
            Double(maxDimension) / Double(image.height)
        )
        let w = max(1, Int(Double(image.width) * scale))
        let h = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(
            data: nil, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }

    private static func encodeJPEG(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: quality,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
