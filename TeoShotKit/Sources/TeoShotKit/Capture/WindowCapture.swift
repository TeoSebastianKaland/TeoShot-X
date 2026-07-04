import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Captures a single window via a desktop-independent SCContentFilter:
/// the filter contains ONLY the target window, so nothing else on screen
/// — including TeoShot's own pick-mode overlay — can appear in the image,
/// and occlusion doesn't matter. Always captured shadowless at 1:1;
/// when the shadow setting is on, WindowShadow composites one afterward
/// (letting SCK draw it would downscale the window into the canvas).
public struct WindowCapture: Capturable {
    public let kind: CaptureKind = .window

    private let windowID: CGWindowID
    private let includeShadow: Bool

    public init(windowID: CGWindowID, includeShadow: Bool) {
        self.windowID = windowID
        self.includeShadow = includeShadow
    }

    public func capture() async throws -> CaptureResult {
        let content = try await SCShareableContent.excludingDesktopWindows(
            true, onScreenWindowsOnly: true
        )
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            throw CaptureError.windowNotFound
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let contentSize = filter.contentRect.size

        let configuration = SCStreamConfiguration()
        configuration.ignoreShadowsSingleWindow = true
        configuration.width = Int(contentSize.width * scale)
        configuration.height = Int(contentSize.height * scale)
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.scalesToFit = false

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: configuration
        )
        let result = CaptureResult(
            image: image,
            scale: scale,
            displayID: nil,
            kind: .window
        )
        return includeShadow ? WindowShadow.composited(result) : result
    }
}
