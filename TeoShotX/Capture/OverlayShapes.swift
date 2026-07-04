import SwiftUI

/// Dim layer covering a display with an optional cutout (the area
/// selection or the hovered window) left undimmed.
struct DimShape: Shape {
    var cutout: CGRect?
    var cutoutCornerRadius: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        if let cutout {
            if cutoutCornerRadius > 0 {
                path.addRoundedRect(
                    in: cutout,
                    cornerSize: CGSize(width: cutoutCornerRadius, height: cutoutCornerRadius)
                )
            } else {
                path.addRect(cutout)
            }
        }
        return path
    }
}
