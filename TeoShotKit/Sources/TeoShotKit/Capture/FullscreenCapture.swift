import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Captures one entire display via ScreenCaptureKit.
public struct FullscreenCapture: Capturable {
    public let kind: CaptureKind = .fullscreen

    private let displayID: CGDirectDisplayID?

    /// - Parameter displayID: display to capture; `nil` means the main display.
    public init(displayID: CGDirectDisplayID? = nil) {
        self.displayID = displayID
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

        let filter = SCContentFilter(display: display, excludingWindows: [])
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
