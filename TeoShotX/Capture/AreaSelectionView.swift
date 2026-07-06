import SwiftUI
import TeoShotKit

/// The selection surface drawn over one display: dim layer with a live
/// cutout, crosshair guides, pixel magnifier, and size badge.
struct AreaSelectionView: View {
    let backdrop: CGImage?
    let displayScale: CGFloat
    /// Freeze mode: the backdrop renders opaquely UNDER the dim layer, so
    /// the user selects against the moment the overlay opened, not the
    /// live screen behind it.
    let frozen: Bool
    let initialCursor: CGPoint?
    let onSelect: (CGRect) -> Void
    let onCancel: () -> Void

    @State private var hover: CGPoint?
    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?

    /// Drags smaller than this are a stray click, not a selection.
    private let minimumSelection: CGFloat = 3

    var body: some View {
        GeometryReader { geo in
            let bounds = CGRect(origin: .zero, size: geo.size)
            let selection = currentSelection(in: bounds)
            let cursor = dragCurrent ?? hover

            ZStack(alignment: .topLeading) {
                if frozen, let backdrop {
                    Image(decorative: backdrop, scale: displayScale)
                        .resizable()
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                DimShape(cutout: selection)
                    .fill(Color.black.opacity(0.28), style: FillStyle(eoFill: true))

                if selection == nil, let cursor {
                    CrosshairShape(point: cursor)
                        .stroke(Color.white.opacity(0.85), lineWidth: 1)
                        .shadow(color: .black.opacity(0.6), radius: 1)
                }

                if let selection {
                    selectionChrome(selection, in: bounds)
                }

                if let cursor, let backdrop {
                    MagnifierLoupe(
                        backdrop: backdrop,
                        displayScale: displayScale,
                        cursor: cursor,
                        label: loupeLabel(cursor: cursor, selection: selection)
                    )
                    .position(loupePosition(for: cursor, in: bounds))
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        if dragStart == nil { dragStart = value.startLocation }
                        dragCurrent = value.location
                    }
                    .onEnded { _ in
                        defer {
                            dragStart = nil
                            dragCurrent = nil
                        }
                        guard let selection,
                              selection.width >= minimumSelection,
                              selection.height >= minimumSelection
                        else {
                            onCancel()
                            return
                        }
                        onSelect(selection)
                    }
            )
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let point): hover = point
                case .ended: hover = nil
                }
            }
            .onAppear { hover = initialCursor }
        }
        .ignoresSafeArea()
    }

    private func currentSelection(in bounds: CGRect) -> CGRect? {
        guard let dragStart, let dragCurrent else { return nil }
        let raw = DisplayGeometry.normalizedRect(from: dragStart, to: dragCurrent)
        return DisplayGeometry.wholePointRect(DisplayGeometry.clamped(raw, to: bounds))
    }

    @ViewBuilder
    private func selectionChrome(_ selection: CGRect, in bounds: CGRect) -> some View {
        Rectangle()
            .stroke(Color.white.opacity(0.95), lineWidth: 1)
            .shadow(color: .black.opacity(0.55), radius: 1.5)
            .frame(width: selection.width, height: selection.height)
            .position(x: selection.midX, y: selection.midY)

        // The loupe's label already shows the size at the drag corner;
        // a corner badge on top of it would read double. Only badge when
        // there is no loupe to carry the size.
        if backdrop == nil {
            Text("\(Int(selection.width)) × \(Int(selection.height))")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.72), in: Capsule())
                .position(sizeBadgePosition(for: selection, in: bounds))
                .allowsHitTesting(false)
        }
    }

    private func loupeLabel(cursor: CGPoint, selection: CGRect?) -> String {
        if let selection {
            return "\(Int(selection.width)) × \(Int(selection.height))"
        }
        return "\(Int(cursor.x)), \(Int(cursor.y))"
    }

    private func sizeBadgePosition(for selection: CGRect, in bounds: CGRect) -> CGPoint {
        let below = selection.maxY + 16
        let y = below > bounds.maxY - 14 ? selection.maxY - 16 : below
        let x = min(max(selection.maxX - 30, 40), bounds.maxX - 44)
        return CGPoint(x: x, y: y)
    }

    private func loupePosition(for cursor: CGPoint, in bounds: CGRect) -> CGPoint {
        let offset: CGFloat = 86
        let x = cursor.x + offset + 60 > bounds.maxX ? cursor.x - offset : cursor.x + offset
        let y = cursor.y + offset + 84 > bounds.maxY ? cursor.y - offset - 20 : cursor.y + offset
        return CGPoint(x: x, y: y)
    }
}

/// Guide lines spanning the display through the cursor.
private struct CrosshairShape: Shape {
    var point: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: point.x, y: rect.minY))
        path.addLine(to: CGPoint(x: point.x, y: rect.maxY))
        path.move(to: CGPoint(x: rect.minX, y: point.y))
        path.addLine(to: CGPoint(x: rect.maxX, y: point.y))
        return path
    }
}

/// Circular pixel loupe fed by the pre-selection screen snapshot.
private struct MagnifierLoupe: View {
    let backdrop: CGImage
    let displayScale: CGFloat
    let cursor: CGPoint
    let label: String

    /// Points of screen shown inside the loupe; odd so a center pixel exists.
    private let span: CGFloat = 17
    private let diameter: CGFloat = 116

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                if let crop = croppedBackdrop() {
                    Image(decorative: crop, scale: 1)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: diameter, height: diameter)
                }
                // Hairline guides + center-pixel box, shadowed so they
                // survive light and dark content alike.
                CrosshairShape(point: CGPoint(x: diameter / 2, y: diameter / 2))
                    .stroke(Color.white.opacity(0.4), lineWidth: 1)
                    .shadow(color: .black.opacity(0.8), radius: 0.5)
                Rectangle()
                    .stroke(Color.white.opacity(0.95), lineWidth: 1)
                    .shadow(color: .black.opacity(0.9), radius: 1)
                    .frame(width: diameter / span, height: diameter / span)
            }
            .frame(width: diameter, height: diameter)
            .background(Color.black)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.95), lineWidth: 1.5))
            .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1).padding(-1))
            .shadow(color: .black.opacity(0.45), radius: 10, y: 4)

            Text(label)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.72), in: Capsule())
        }
    }

    private func croppedBackdrop() -> CGImage? {
        let sidePixels = span * displayScale
        let crop = CGRect(
            x: cursor.x * displayScale - sidePixels / 2,
            y: cursor.y * displayScale - sidePixels / 2,
            width: sidePixels,
            height: sidePixels
        )
        return backdrop.cropping(to: crop)
    }
}
