import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Captures one entire display via ScreenCaptureKit. App-owned chrome that
/// must never appear in a still (the webcam bubble) is excluded by window ID.
public struct FullscreenCapture: Capturable {
    public let kind: CaptureKind = .fullscreen

    private let displayID: CGDirectDisplayID?
    private let excludedWindowIDs: [CGWindowID]
    private let hidesDesktopIcons: Bool

    /// - Parameter displayID: display to capture; `nil` means the main display.
    public init(
        displayID: CGDirectDisplayID? = nil,
        excludedWindowIDs: [CGWindowID] = [],
        hidesDesktopIcons: Bool = false
    ) {
        self.displayID = displayID
        self.excludedWindowIDs = excludedWindowIDs
        self.hidesDesktopIcons = hidesDesktopIcons
    }

    public func capture() async throws -> CaptureResult {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true
        )
        let wantedID = displayID ?? CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == wantedID })
            ?? content.displays.first
        else {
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
        configuration.width = Int(CGFloat(display.width) * scale)
        configuration.height = Int(CGFloat(display.height) * scale)
        configuration.showsCursor = false
        configuration.captureResolution = .best

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: configuration
        )
        return CaptureResult(
            image: image,
            scale: scale,
            displayID: display.displayID,
            kind: .fullscreen
        )
    }
}
