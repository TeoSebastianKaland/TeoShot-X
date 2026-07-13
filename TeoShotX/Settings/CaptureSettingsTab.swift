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
                Toggle("Freeze screen during area selection", isOn: $settings.freezesScreenDuringAreaSelection)
                Toggle("Hide desktop icons in captures", isOn: $settings.hidesDesktopIconsDuringCapture)
            }

            Section("Recording Audio") {
                Toggle("Capture system audio", isOn: $settings.recordsSystemAudio)
                Toggle("Capture microphone", isOn: $settings.recordsMicrophone)
                Text("The microphone asks for permission the first time you record with it enabled.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Recording Overlays") {
                Toggle("Show mouse clicks", isOn: $settings.showsClickRipples)
                Toggle("Show keystrokes", isOn: $settings.showsKeystrokeOverlay)
                Text("Overlays need Input Monitoring access, asked for on the first recording; a fresh grant takes effect after relaunching TeoShot X.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Webcam Bubble") {
                Toggle("Show webcam while recording", isOn: $settings.showsWebcamOverlay)
                Picker("Shape", selection: $settings.webcamShape) {
                    Text("Circle").tag(WebcamShape.circle)
                    Text("Rounded rectangle").tag(WebcamShape.roundedRectangle)
                }
                Picker("Size", selection: $settings.webcamSize) {
                    Text("Small").tag(WebcamSize.small)
                    Text("Medium").tag(WebcamSize.medium)
                    Text("Large").tag(WebcamSize.large)
                }
                .pickerStyle(.segmented)
                Text("Drag the bubble to reposition it; hover it for shape and size controls. The camera asks for permission on the first recording.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("GIF Export") {
                Picker("Frame rate", selection: $settings.gifFramesPerSecond) {
                    ForEach(fpsOptions, id: \.self) { fps in
                        Text("\(fps) fps").tag(fps)
                    }
                }
                Picker("Maximum width", selection: $settings.gifMaxWidthPixels) {
                    ForEach(widthOptions, id: \.self) { width in
                        Text("\(width) px").tag(width)
                    }
                }
                Text("GIF is a preview format — higher values grow files fast. Wider recordings are downscaled to the maximum width.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// A hand-edited non-preset value shows as its own option rather than
    /// silently snapping (same contract as the history disk budget).
    private var fpsOptions: [Int] {
        Self.options([5, 10, 15, 20, 30], including: settings.gifFramesPerSecond)
    }

    private var widthOptions: [Int] {
        Self.options([320, 480, 640, 800, 1280], including: settings.gifMaxWidthPixels)
    }

    private static func options(_ presets: [Int], including current: Int) -> [Int] {
        presets.contains(current) ? presets : (presets + [current]).sorted()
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
