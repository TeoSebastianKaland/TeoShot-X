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

    private var isVideo: Bool { item.recordingResult != nil }

    private var thumbnail: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black.opacity(0.65)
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
            if let duration = item.duration {
                durationBadge(duration)
            }
        }
        .frame(width: size.width, height: size.height - barHeight)
    }

    private func durationBadge(_ duration: TimeInterval) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "video.fill")
                .font(.system(size: 8, weight: .semibold))
            Text(RecordingTimeFormat.minutesSeconds(duration))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.black.opacity(0.62), in: Capsule())
        .padding(7)
        .allowsHitTesting(false)
    }

    private var actionBar: some View {
        HStack(spacing: 2) {
            barButton("Save", systemImage: "square.and.arrow.down") {
                controller.save(item)
            }
            if isVideo {
                barButton("Trim / GIF", systemImage: "scissors") {
                    controller.trim(item)
                }
            } else {
                barButton("Copy", systemImage: "doc.on.doc") {
                    controller.copy(item)
                }
                barButton("Annotate", systemImage: "pencil.and.outline") {
                    controller.annotate(item)
                }
                barButton("Pin", systemImage: "pin") {
                    controller.pin(item)
                }
            }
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
