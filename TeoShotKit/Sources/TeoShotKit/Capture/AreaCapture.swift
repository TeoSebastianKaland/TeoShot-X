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
    private let hidesDesktopIcons: Bool

    public init(
        displayID: CGDirectDisplayID,
        sourceRect: CGRect,
        excludedWindowIDs: [CGWindowID] = [],
        hidesDesktopIcons: Bool = false
    ) {
        self.displayID = displayID
        self.sourceRect = sourceRect
        self.excludedWindowIDs = excludedWindowIDs
        self.hidesDesktopIcons = hidesDesktopIcons
    }

    public func capture() async throws -> CaptureResult {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true
        )
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.noDisplayFound
        }
        let excluded = content.windows.filter {
            excludedWindowIDs.contains($0.windowID)
                || (hidesDesktopIcons && DesktopIconWindows.isDesktopIconWindow(
                    ownerBundleID: $0.owningApplication?.bundleIdentifier,
                    windowLayer: $0.windowLayer))
        }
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
