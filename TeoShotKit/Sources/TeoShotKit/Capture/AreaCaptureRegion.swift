import CoreGraphics

/// The last area-capture selection, persisted so "Capture Previous Area"
/// can re-grab the exact region without a selection session. Coordinates
/// match AreaSelectionController.Selection: display-local, top-left
/// origin, whole points.
public struct AreaCaptureRegion: Codable, Equatable, Sendable {
    public var displayID: CGDirectDisplayID
    public var sourceRect: CGRect

    public init(displayID: CGDirectDisplayID, sourceRect: CGRect) {
        self.displayID = displayID
        self.sourceRect = sourceRect
    }

    /// Whether the region still lies fully inside a display of the given
    /// point size. False for an empty rect or any overhang — a re-fire
    /// must never capture a clipped or off-screen rect; whether a display
    /// with this ID is even attached is the caller's (app-layer) check.
    public func fits(inDisplaySizePoints size: CGSize) -> Bool {
        guard sourceRect.width > 0, sourceRect.height > 0 else { return false }
        return CGRect(origin: .zero, size: size).contains(sourceRect)
    }
}
