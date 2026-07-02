import SwiftUI
import TeoShotKit

/// First-run permission onboarding. Shown at launch while Screen Recording
/// is not granted; reachable later from the status menu. Polls the grant
/// while visible so a toggle in System Settings is reflected live.
struct OnboardingView: View {
    var permissions: PermissionsModel
    var onFinished: () -> Void

    @AppStorage("didRequestScreenRecording") private var didRequestBefore = false

    var body: some View {
        VStack(spacing: 24) {
            header
            permissionCard
            footer
        }
        .padding(28)
        .padding(.top, 8)
        .frame(width: 460)
        .task {
            // Live refresh while the window is up: a System Settings toggle
            // doesn't notify us, and preflight is cheap.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                permissions.refresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            permissions.refresh()
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .background(
                    Circle().fill(
                        LinearGradient(
                            colors: [.indigo, .teal],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .shadow(color: .indigo.opacity(0.35), radius: 14, y: 6)

            VStack(spacing: 5) {
                Text("Welcome to TeoShot X")
                    .font(.title.weight(.semibold))
                Text("Screenshots, recordings, and annotation — right from your menu bar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var permissionCard: some View {
        HStack(spacing: 14) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 26))
                .foregroundStyle(granted ? .green : .orange)
                .contentTransition(.symbolEffect(.replace))

            VStack(alignment: .leading, spacing: 3) {
                Text("Screen Recording")
                    .font(.headline)
                Text(granted
                     ? "Access granted — you're all set."
                     : "Required to capture the screen. macOS will ask once; you can change it anytime in Privacy & Security.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            if !granted {
                Button(didRequestBefore ? "Open Settings…" : "Grant Access") {
                    requestOrOpenSettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.spring(duration: 0.35), value: granted)
    }

    private var footer: some View {
        HStack {
            Label("All processing happens on your Mac.", systemImage: "lock.fill")
                .font(.caption)
                .foregroundStyle(.tertiary)

            Spacer()

            if granted {
                Button("Continue") { onFinished() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Not Now") { onFinished() }
                    .controlSize(.large)
            }
        }
    }

    private var granted: Bool { permissions.screenRecordingGranted }

    private func requestOrOpenSettings() {
        if permissions.requestScreenRecordingAccess() { return }
        if didRequestBefore {
            // The one-time system prompt is spent; send the user to the pane.
            openPrivacySettings()
        }
        didRequestBefore = true
    }

    private func openPrivacySettings() {
        let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        if let url = URL(string: pane) {
            NSWorkspace.shared.open(url)
        }
    }
}

#Preview {
    OnboardingView(permissions: PermissionsModel()) {}
}
