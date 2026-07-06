import AppKit

/// Writes a capture to a pasteboard as an image, sized in points so pastes
/// stay retina-correct. Slice 1's interim delivery; the Quick Access
/// Overlay's Copy action reuses it from M1 Slice 4 on.
public enum CapturePasteboard {
    @discardableResult
    @MainActor
    public static func write(
        _ result: CaptureResult,
        to pasteboard: NSPasteboard = .general
    ) -> Bool {
        let image = NSImage(cgImage: result.image, size: result.pointSize)
        pasteboard.clearContents()
        return pasteboard.writeObjects([image])
    }

    /// OCR delivery: recognized text straight to the pasteboard.
    @discardableResult
    @MainActor
    public static func write(
        text: String,
        to pasteboard: NSPasteboard = .general
    ) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}
