import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Captures a region of one display via ScreenCaptureKit. The selection
/// UI's own overlay windows are excluded from the content filter so the
/// saved image shows the clean screen — no dim layer, no crosshair.
public struct AreaCapture: Capturable {
    public let kind: CaptureKind = .area

    private let displayID: CGDirectDisplayID
    /// Display-local, top-left origin, in points.
    private let sourceRect: CGRect
    private let excludedWindowIDs: [CGWindowID]

    public init(
        displayID: CGDirectDisplayID,
        sourceRect: CGRect,
        excludedWindowIDs: [CGWindowID] = []
    ) {
        self.displayID = displayID
        self.sourceRect = sourceRect
        self.excludedWindowIDs = excludedWindowIDs
    }

    public func capture() async throws -> CaptureResult {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true
        )
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.noDisplayFound
        }
        let excluded = content.windows.filter { excludedWindowIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let scale = CGFloat(filter.pointPixelScale)

        let configuration = SCStreamConfiguration()
        configuration.sourceRect = sourceRect
        configuration.width = Int(sourceRect.width * scale)
        configuration.height = Int(sourceRect.height * scale)
        configuration.showsCursor = false
        configuration.captureResolution = .best

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: configuration
        )
        return CaptureResult(
            image: image,
            scale: scale,
            displayID: displayID,
            kind: .area
        )
    }
}
