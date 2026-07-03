import SwiftUI
import TeoShotKit

/// The corner stack of capture cards. Oldest at the top, newest springs
/// in at the bottom, nearest the screen corner.
struct QuickAccessStackView: View {
    var controller: QuickAccessOverlayController

    var body: some View {
        VStack(spacing: QuickAccessOverlayController.cardSpacing) {
            ForEach(controller.items) { item in
                QuickAccessCard(item: item, controller: controller)
                    .transition(.asymmetric(
                        insertion: .move(edge: .leading).combined(with: .opacity),
                        removal: .scale(scale: 0.85).combined(with: .opacity)
                    ))
            }
        }
        .padding(QuickAccessOverlayController.contentPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(
            .spring(response: 0.42, dampingFraction: 0.78),
            value: controller.items
        )
    }
}

private struct QuickAccessCard: View {
    let item: QuickAccessItem
    var controller: QuickAccessOverlayController

    private let size = QuickAccessOverlayController.cardSize
    private let barHeight: CGFloat = 36

    var body: some View {
        VStack(spacing: 0) {
            thumbnail
            actionBar
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 12, y: 5)
    }

    private var thumbnail: some View {
        ZStack {
            Image(nsImage: item.thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height - barHeight)
                .clipped()
            CaptureDragSource(
                item: item,
                options: controller.saveOptions,
                onDraggedOut: { controller.draggedOut(item) }
            )
        }
        .frame(width: size.width, height: size.height - barHeight)
    }

    private var actionBar: some View {
        HStack(spacing: 2) {
            barButton("Save", systemImage: "square.and.arrow.down") {
                controller.save(item)
            }
            barButton("Copy", systemImage: "doc.on.doc") {
                controller.copy(item)
            }
            barButton("Annotate", systemImage: "pencil.and.outline") {}
                .disabled(true)
                .help("Annotation arrives with the editor")
            Spacer(minLength: 0)
            barButton("Dismiss", systemImage: "xmark") {
                controller.dismiss(item)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: barHeight)
        .background(barBackground)
    }

    private func barButton(
        _ label: String, systemImage: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    @ViewBuilder
    private var barBackground: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: .rect)
        } else {
            Color.clear.background(.ultraThinMaterial)
        }
    }
}
