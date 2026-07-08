import AppKit
import TeoShotKit

/// One capture or recording waiting in the Quick Access Overlay. Stills
/// live in memory until routed somewhere; recordings are already encoded
/// on disk in the temp directory, so the card holds only the pointer —
/// save moves the file, dismiss deletes it.
struct QuickAccessItem: Identifiable, Equatable {
    enum Payload {
        case image(CaptureResult)
        case video(RecordingResult)
    }

    let id = UUID()
    let payload: Payload
    let thumbnail: NSImage
    /// Video only: what the duration badge shows.
    let duration: TimeInterval?
    /// The capture-history record this card resolves when it leaves the
    /// stack (S4c). Nil when the history store is unavailable; the card
    /// behaves identically either way.
    let historyRecordID: UUID?

    init(result: CaptureResult, historyRecordID: UUID? = nil) {
        payload = .image(result)
        thumbnail = NSImage(cgImage: result.image, size: result.pointSize)
        duration = nil
        self.historyRecordID = historyRecordID
    }

    init(recording: RecordingResult, poster: VideoThumbnailer.Poster?, historyRecordID: UUID? = nil) {
        payload = .video(recording)
        self.historyRecordID = historyRecordID
        if let poster {
            thumbnail = NSImage(
                cgImage: poster.firstFrame,
                size: NSSize(width: poster.firstFrame.width, height: poster.firstFrame.height)
            )
            duration = poster.duration
        } else {
            // Poster failed: an empty thumbnail over the card's dark
            // backing, with the session's own duration on the badge.
            thumbnail = NSImage(size: .zero)
            duration = recording.duration
        }
    }

    var imageResult: CaptureResult? {
        if case .image(let result) = payload { return result }
        return nil
    }

    var recordingResult: RecordingResult? {
        if case .video(let result) = payload { return result }
        return nil
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}
