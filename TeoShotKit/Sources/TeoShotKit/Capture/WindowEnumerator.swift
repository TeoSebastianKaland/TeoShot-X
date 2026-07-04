import CoreGraphics
import Foundation
import ScreenCaptureKit

/// A window the pick mode can offer. Frame is CG-global (top-left origin,
/// points), as the window server reports it.
public struct PickableWindow: Identifiable, Equatable, Sendable {
    public let id: CGWindowID
    public let frame: CGRect
    public let title: String?
    public let appName: String?

    public init(id: CGWindowID, frame: CGRect, title: String? = nil, appName: String? = nil) {
        self.id = id
        self.frame = frame
        self.title = title
        self.appName = appName
    }
}

public enum WindowEnumerator {
    /// On-screen, normal-layer windows worth offering in pick mode,
    /// front-to-back. TeoShot's own windows (overlays, settings) are
    /// excluded by process ID.
    public static func pickableWindows(
        excludingProcessID pid: pid_t
    ) async throws -> [PickableWindow] {
        let content = try await SCShareableContent.excludingDesktopWindows(
            true, onScreenWindowsOnly: true
        )
        return content.windows
            .filter { window in
                window.windowLayer == 0
                    && window.isOnScreen
                    && window.owningApplication?.processID != pid
                    && window.frame.width >= 40 && window.frame.height >= 40
            }
            .map {
                PickableWindow(
                    id: $0.windowID,
                    frame: $0.frame,
                    title: $0.title,
                    appName: $0.owningApplication?.applicationName
                )
            }
    }

    /// First (frontmost) window containing the point. Pure so the pick
    /// logic is unit-testable; `windows` must be front-to-back.
    public static func frontmostWindow(
        at point: CGPoint, in windows: [PickableWindow]
    ) -> PickableWindow? {
        windows.first { $0.frame.contains(point) }
    }
}
