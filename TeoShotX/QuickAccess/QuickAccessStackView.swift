import SwiftUI
import TeoShotKit

/// The corner stack of capture cards. Oldest at the top, newest springs
/// in at the bottom, nearest the screen corner. Once the cards outgrow the
/// screen the stack scrolls; a new capture always brings it back down.
struct QuickAccessStackView: View {
    var controller: QuickAccessOverlayController

    private let layout = QuickAccessOverlayController.layout

    @State private var position = ScrollPosition(edge: .bottom)
    @State private var overflow = StackOverflow()

    var body: some View {
        ScrollView(.vertical) {
            cards
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .scrollBounceBehavior(.basedOnSize)
        // A legacy (mouse) scroller would paint a track beside the cards.
        // The cut-off, fading card is the cue that there is more.
        .scrollIndicators(.never)
        .onScrollGeometryChange(for: StackOverflow.self) { geometry in
            StackOverflow(
                above: geometry.visibleRect.minY > 1,
                below: geometry.visibleRect.maxY < geometry.contentSize.height - 1
            )
        } action: { _, new in
            withAnimation(.easeOut(duration: 0.15)) { overflow = new }
        }
        .mask { edgeFade }
        .onChange(of: controller.items) { old, new in
            // Only an arrival scrolls down. Removing a card must not yank
            // the user away from the older one they scrolled up to.
            guard let newest = new.last, !old.contains(newest) else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                position.scrollTo(edge: .bottom)
            }
        }
    }

    /// Softens whichever edge has cards beyond it; fully opaque otherwise,
    /// so a stack that fits looks exactly as if it couldn't scroll.
    private var edgeFade: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [.black.opacity(overflow.above ? 0 : 1), .black],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 44)
            Color.black
            LinearGradient(
                colors: [.black, .black.opacity(overflow.below ? 0 : 1)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 44)
        }
    }

    private var cards: some View {
        VStack(spacing: layout.cardSpacing) {
            ForEach(controller.items) { item in
                QuickAccessCard(item: item, controller: controller)
                    .transition(.asymmetric(
                        insertion: .move(edge: .leading).combined(with: .opacity),
                        removal: .scale(scale: 0.85).combined(with: .opacity)
                    ))
            }
        }
        .padding(layout.contentPadding)
        .frame(maxWidth: .infinity)
        .animation(
            .spring(response: 0.42, dampingFraction: 0.78),
            value: controller.items
        )
    }
}

/// Which edges have cards scrolled out of view.
private struct StackOverflow: Equatable {
    var above = false
    var below = false
}

/// A full-bleed thumbnail at rest; hovering fades an action overlay in on
/// top (scrim + controls) instead of a persistent bar. Hover comes from
/// AlwaysActiveHoverTracker — the panel is never key, so .onHover is blind
/// here (same reason as the pins).
private struct QuickAccessCard: View {
    let item: QuickAccessItem
    var controller: QuickAccessOverlayController

    private let size = QuickAccessOverlayController.layout.cardSize

    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black.opacity(0.65)
            Image(nsImage: item.thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .clipped()
            CaptureDragSource(
                item: item,
                options: controller.saveOptions,
                onDraggedOut: { controller.draggedOut(item) }
            )
            hoverOverlay
            if let duration = item.duration {
                durationBadge(duration)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 12, y: 5)
        .background(
            AlwaysActiveHoverTracker { inside in
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    hovering = inside
                }
            }
        )
    }

    private var isVideo: Bool { item.recordingResult != nil }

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

    /// Opacity-gated, never removed: hidden controls stay in the hierarchy
    /// (accessibility can still reach them) but can't swallow a drag or
    /// click — the history hover row's gating. The scrim never hit-tests,
    /// so a drag starting between buttons falls through to the drag source.
    private var hoverOverlay: some View {
        ZStack {
            scrim
                .allowsHitTesting(false)
            primaryPills
            cornerControls
        }
        .opacity(hovering ? 1 : 0)
        .allowsHitTesting(hovering)
    }

    private var primaryPills: some View {
        HStack(spacing: 10) {
            if isVideo {
                pillButton("Save", systemImage: "square.and.arrow.down") {
                    controller.save(item)
                }
                pillButton("Trim / GIF", systemImage: "scissors") {
                    controller.trim(item)
                }
            } else {
                pillButton("Copy", systemImage: "doc.on.doc") {
                    controller.copy(item)
                }
                pillButton("Save", systemImage: "square.and.arrow.down") {
                    controller.save(item)
                }
            }
        }
    }

    /// Pin top-left, Annotate bottom-left (shortest cursor travel from the
    /// corner the stack lives in), Dismiss top-right. Bottom-right stays
    /// empty everywhere — it's the duration badge's home on video cards.
    private var cornerControls: some View {
        ZStack {
            if !isVideo {
                cornerButton("Pin", systemImage: "pin") {
                    controller.pin(item)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                cornerButton("Annotate", systemImage: "pencil") {
                    controller.annotate(item)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            cornerButton("Dismiss", systemImage: "xmark") {
                controller.dismiss(item)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .padding(7)
    }

    private func pillButton(
        _ label: String, systemImage: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(scrim)
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func cornerButton(
        _ label: String, systemImage: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(scrim)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    /// The pin chrome's contrast recipe: blur keeps it native, the black
    /// layer guarantees white glyphs stay legible over light captures.
    private var scrim: some View {
        Color.black.opacity(0.45).background(.ultraThinMaterial)
    }
}
