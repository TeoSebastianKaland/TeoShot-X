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

/// How long history records live. Retention deletes RECORDS AND THEIR
/// THUMBNAILS ONLY — files the user saved belong to the user and are
/// never touched.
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

/// One remembered capture: metadata plus a small JPEG thumbnail — never
/// the full bitmap. The thumbnail is a preview aid; "restore" means
/// reveal/reopen of the saved file when one exists.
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
/// Access card leaves the stack. Pruning runs at BOTH explicit triggers:
/// app launch (`pruneExpired`) and every insert (`record`).
@MainActor
public final class CaptureHistoryStore {
    /// Hard cap for stored thumbnails.
    public static let thumbnailByteCap = 40 * 1024

    /// Posted (main actor, no payload, object = the store) after any
    /// mutation that actually changed the ledger — insert, disposition
    /// update, delete, or a prune that removed something. No-op calls
    /// (missing id, nothing expired) stay silent. Live UI subscribes to
    /// this instead of reaching into SwiftData.
    public static let didChangeNotification =
        Notification.Name("CaptureHistoryStore.didChange")

    /// Synced from settings by the app layer.
    public var retention: HistoryRetention = .oneWeek

    private let container: ModelContainer
    private let context: ModelContext

    /// On-disk store at `url` (Application Support by default), or fully
    /// in-memory for tests.
    public init(inMemory: Bool = false, url: URL? = nil) throws {
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        } else {
            let storeURL = url ?? Self.defaultStoreURL()
            try FileManager.default.createDirectory(
                at: storeURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            configuration = ModelConfiguration(url: storeURL)
        }
        container = try ModelContainer(
            for: CaptureHistoryRecord.self,
            configurations: configuration
        )
        context = ModelContext(container)
        context.autosaveEnabled = false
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
    @discardableResult
    public func record(
        kind: HistoryItemKind,
        capturedAt: Date,
        pixelWidth: Int,
        pixelHeight: Int,
        duration: TimeInterval? = nil,
        thumbnailSource: CGImage? = nil,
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
        return id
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
        context.delete(record)
        try? context.save()
        postDidChange()
    }

    // MARK: - Retention

    /// The launch trigger (the insert trigger calls this too). Deletes
    /// expired records — and with them their thumbnails — nothing else:
    /// files at `savedPath` are the user's and are deliberately untouched.
    public func pruneExpired(now: Date = Date()) {
        guard let interval = retention.interval else { return }
        let cutoff = now.addingTimeInterval(-interval)
        let descriptor = FetchDescriptor<CaptureHistoryRecord>(
            predicate: #Predicate { $0.capturedAt < cutoff }
        )
        guard let expired = try? context.fetch(descriptor), !expired.isEmpty else { return }
        for record in expired {
            context.delete(record)
        }
        try? context.save()
        postDidChange()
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
