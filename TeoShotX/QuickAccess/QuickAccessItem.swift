import AppKit
import TeoShotKit

/// One capture waiting in the Quick Access Overlay. The capture lives in
/// memory until the user routes it somewhere (save, copy, drag) or
/// dismisses it — nothing touches disk before that.
struct QuickAccessItem: Identifiable, Equatable {
    let id = UUID()
    let result: CaptureResult
    let thumbnail: NSImage

    init(result: CaptureResult) {
        self.result = result
        self.thumbnail = NSImage(cgImage: result.image, size: result.pointSize)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}
