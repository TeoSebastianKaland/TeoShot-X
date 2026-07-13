import SwiftUI
import TeoShotKit

struct HotkeySettingsTab: View {
    var hotkeys: HotkeyRegistry

    var body: some View {
        Form {
            Section("Capture") {
                recorderRow("Capture Area", action: .captureArea)
                recorderRow("Capture Previous Area", action: .capturePreviousArea)
                recorderRow("Capture Window", action: .captureWindow)
                recorderRow("Capture Fullscreen", action: .captureFullscreen)
                recorderRow("Capture Text", action: .captureText)
                recorderRow("Scrolling Capture", action: .scrollCapture)
            }

            Section("Recording") {
                recorderRow("Record Screen", action: .recordScreen)
                recorderRow("Record Window", action: .recordWindow)
            }
        }
        .formStyle(.grouped)
    }

    private func recorderRow(_ label: String, action: HotkeyActionID) -> some View {
        LabeledContent(label) {
            HotkeyRecorderView(
                combo: hotkeys.bindings[action],
                record: { combo in bind(combo, to: action) },
                clear: { hotkeys.unbind(action) }
            )
        }
    }

    /// Returns a user-facing error, or nil on success.
    private func bind(_ combo: HotkeyCombo, to action: HotkeyActionID) -> String? {
        do {
            try hotkeys.bind(combo, to: action)
            return nil
        } catch HotkeyError.conflict(let owner) {
            return "Already used by “\(owner.rawValue)”"
        } catch {
            return "macOS refused this shortcut — another app may already use it."
        }
    }
}

/// Click (or focus + Return) to record; press the new combination; Esc
/// cancels. Rebinding goes through HotkeyRegistry so conflict detection and
/// persistence apply.
struct HotkeyRecorderView: View {
    var combo: HotkeyCombo?
    var record: (HotkeyCombo) -> String?
    var clear: () -> Void

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    isRecording ? stopRecording() : startRecording()
                } label: {
                    Text(buttonTitle)
                        .frame(minWidth: 120)
                        .contentTransition(.numericText())
                }
                .buttonStyle(.bordered)
                .tint(isRecording ? .accentColor : .primary)
                .accessibilityLabel(isRecording ? "Recording shortcut" : "Record shortcut")

                if combo != nil && !isRecording {
                    Button {
                        clear()
                        errorMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear shortcut")
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onDisappear { stopRecording() }
    }

    private var buttonTitle: String {
        if isRecording { return "Press shortcut…" }
        return combo?.description ?? "Record Shortcut"
    }

    private func startRecording() {
        errorMessage = nil
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleKeyDown(event)
            return nil // swallow keystrokes while recording
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) {
        var modifiers: HotkeyCombo.Modifiers = []
        let flags = event.modifierFlags
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }

        if event.keyCode == 53 && modifiers.isEmpty { // Esc cancels
            stopRecording()
            return
        }
        guard !modifiers.subtracting([.shift]).isEmpty else {
            errorMessage = "Include ⌘, ⌥ or ⌃"
            return // keep recording until a valid combo or Esc
        }

        errorMessage = record(HotkeyCombo(keyCode: UInt32(event.keyCode), modifiers: modifiers))
        stopRecording()
    }
}
