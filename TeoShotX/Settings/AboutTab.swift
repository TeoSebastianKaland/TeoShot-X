import SwiftUI
import TeoShotKit

struct AboutTab: View {
    var body: some View {
        VStack(spacing: 12) {
            iconBadge

            Text("TeoShot X")
                .font(.title2.weight(.semibold))
            Text("Version \(TeoShotKitInfo.version)")
                .font(.callout)
                .foregroundStyle(.secondary)

            Text("Screenshots, recordings, and annotation — all on your Mac.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    private var iconBadge: some View {
        let symbol = Image(systemName: "camera.viewfinder")
            .font(.system(size: 30, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 68, height: 68)
            .background(
                Circle().fill(
                    LinearGradient(
                        colors: [.indigo, .teal],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            )

        return Group {
            if #available(macOS 26.0, *) {
                symbol.glassEffect(.regular, in: .circle)
            } else {
                symbol
            }
        }
    }
}
