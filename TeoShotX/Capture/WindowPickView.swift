import SwiftUI
import TeoShotKit

/// Pick-mode surface for one display: light dim everywhere except the
/// hovered window, which gets an accent highlight; click captures it.
struct WindowPickView: View {
    let windows: [PickableWindow]
    /// This display's bounds in CG-global space (top-left origin).
    let displayBoundsCG: CGRect
    let initialCursorCG: CGPoint?
    let onPick: (PickableWindow) -> Void
    let onCancel: () -> Void

    @State private var hovered: PickableWindow?

    /// macOS windows render with ~10pt corner radius; match it so the
    /// highlight hugs the window shape.
    private let windowCornerRadius: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let bounds = CGRect(origin: .zero, size: geo.size)
            let highlight = highlightRect(in: bounds)

            ZStack(alignment: .topLeading) {
                DimShape(cutout: highlight, cutoutCornerRadius: windowCornerRadius)
                    .fill(Color.black.opacity(0.22), style: FillStyle(eoFill: true))

                if let highlight {
                    RoundedRectangle(cornerRadius: windowCornerRadius, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: highlight.width, height: highlight.height)
                        .position(x: highlight.midX, y: highlight.midY)
                    RoundedRectangle(cornerRadius: windowCornerRadius, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2.5)
                        .frame(width: highlight.width, height: highlight.height)
                        .position(x: highlight.midX, y: highlight.midY)

                    if let appName = hovered?.appName {
                        Text(appName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .position(x: highlight.midX, y: max(highlight.minY - 18, 14))
                            .allowsHitTesting(false)
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let point): updateHover(localPoint: point)
                case .ended: hovered = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onEnded { value in
                        updateHover(localPoint: value.location)
                        if let hovered {
                            onPick(hovered)
                        } else {
                            onCancel()
                        }
                    }
            )
            .onAppear {
                if let initialCursorCG, displayBoundsCG.contains(initialCursorCG) {
                    hovered = WindowEnumerator.frontmostWindow(at: initialCursorCG, in: windows)
                }
            }
        }
        .ignoresSafeArea()
    }

    private func updateHover(localPoint: CGPoint) {
        let global = CGPoint(
            x: localPoint.x + displayBoundsCG.minX,
            y: localPoint.y + displayBoundsCG.minY
        )
        hovered = WindowEnumerator.frontmostWindow(at: global, in: windows)
    }

    private func highlightRect(in bounds: CGRect) -> CGRect? {
        guard let hovered else { return nil }
        let local = DisplayGeometry.topLeftLocalRect(
            fromCGGlobal: hovered.frame, displayBoundsCG: displayBoundsCG
        )
        let clipped = local.intersection(bounds)
        return clipped.isNull || clipped.isEmpty ? nil : clipped
    }
}
