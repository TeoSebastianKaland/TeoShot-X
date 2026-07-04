import SwiftUI
import TeoShotKit

struct CaptureSettingsTab: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Form {
            Section("Save To") {
                LabeledContent("Location") {
                    HStack(spacing: 8) {
                        Text(abbreviatedPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") { chooseFolder() }
                    }
                }

                TextField("File name template", text: $settings.fileNamingTemplate)
                Text("Tokens: %Y year · %y 2-digit year · %m month · %d day · %H hour · %M minute · %S second")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Image") {
                Picker("Format", selection: $settings.imageFormat) {
                    ForEach(ImageFormat.allCases, id: \.self) { format in
                        Text(format.rawValue.uppercased()).tag(format)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Retina scaling", selection: $settings.retinaScaling) {
                    Text("Native (2x)").tag(RetinaScaling.native)
                    Text("Downscaled (1x)").tag(RetinaScaling.downscaled1x)
                }

                Toggle("Window captures include shadow", isOn: $settings.windowCaptureIncludesShadow)
            }

            Section("Recording Audio") {
                Toggle("Capture system audio", isOn: $settings.recordsSystemAudio)
                Toggle("Capture microphone", isOn: $settings.recordsMicrophone)
                Text("The microphone asks for permission the first time you record with it enabled.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var abbreviatedPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = settings.saveLocation.path
        return path.hasPrefix(home)
            ? "~" + path.dropFirst(home.count)
            : path
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.saveLocation
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            settings.saveLocation = url
        }
    }
}
