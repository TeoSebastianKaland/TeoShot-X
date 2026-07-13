import Foundation
import Observation

/// Output format for still captures.
public enum ImageFormat: String, CaseIterable, Codable, Sendable {
    case png
    case jpeg

    public var fileExtension: String { rawValue }
}

/// How captures taken on a Retina display are scaled when saved.
public enum RetinaScaling: String, CaseIterable, Codable, Sendable {
    /// Keep native pixel density (2x on Retina).
    case native
    /// Downscale to 1x points-size.
    case downscaled1x
}

/// Single typed source of truth for user preferences, UserDefaults-backed.
/// Every configurable behavior reads from here; features never touch
/// UserDefaults directly. Unknown/corrupt stored values fall back to
/// defaults rather than failing.
@Observable @MainActor
public final class SettingsStore {
    /// Directory captures are saved to. Default: the user's Desktop.
    public var saveLocation: URL {
        didSet { defaults.set(saveLocation.path, forKey: Key.saveLocation) }
    }

    /// File-name template; token rendering ships with the capture pipeline
    /// (M1). Tokens follow strftime-style placeholders.
    public var fileNamingTemplate: String {
        didSet { defaults.set(fileNamingTemplate, forKey: Key.fileNamingTemplate) }
    }

    public var imageFormat: ImageFormat {
        didSet { defaults.set(imageFormat.rawValue, forKey: Key.imageFormat) }
    }

    public var retinaScaling: RetinaScaling {
        didSet { defaults.set(retinaScaling.rawValue, forKey: Key.retinaScaling) }
    }

    /// Whether window captures include the standard macOS window shadow.
    public var windowCaptureIncludesShadow: Bool {
        didSet { defaults.set(windowCaptureIncludesShadow, forKey: Key.windowCaptureShadow) }
    }

    /// Freeze mode for area capture: the overlay shows the moment the
    /// selection started and the result is cropped from that frozen frame,
    /// so on-screen motion can't shift under the crosshair.
    public var freezesScreenDuringAreaSelection: Bool {
        didSet { defaults.set(freezesScreenDuringAreaSelection, forKey: Key.freezeAreaSelection) }
    }

    /// Hide Finder's desktop icons in captures and recordings — clean
    /// wallpaper without cleaning the actual desktop.
    public var hidesDesktopIconsDuringCapture: Bool {
        didSet { defaults.set(hidesDesktopIconsDuringCapture, forKey: Key.hideDesktopIcons) }
    }

    /// Whether recordings capture system (application) audio. Default on:
    /// a screen recording of something making sound is usually meant to
    /// keep that sound.
    public var recordsSystemAudio: Bool {
        didSet { defaults.set(recordsSystemAudio, forKey: Key.recordsSystemAudio) }
    }

    /// Whether recordings capture the microphone. Default off: mic pickup
    /// is opt-in, and enabling it is what triggers the one-time mic TCC
    /// prompt.
    public var recordsMicrophone: Bool {
        didSet { defaults.set(recordsMicrophone, forKey: Key.recordsMicrophone) }
    }

    /// Recording overlay: expanding ripple at each mouse click. Default
    /// off; enabling either overlay triggers the one-time Input Monitoring
    /// TCC prompt on the next recording.
    public var showsClickRipples: Bool {
        didSet { defaults.set(showsClickRipples, forKey: Key.showsClickRipples) }
    }

    /// Recording overlay: a HUD capsule showing the latest keystroke chord.
    public var showsKeystrokeOverlay: Bool {
        didSet { defaults.set(showsKeystrokeOverlay, forKey: Key.showsKeystrokeOverlay) }
    }

    /// Whether recordings show the on-screen webcam bubble. Default off;
    /// enabling it triggers the one-time camera TCC prompt on the next
    /// recording.
    public var showsWebcamOverlay: Bool {
        didSet { defaults.set(showsWebcamOverlay, forKey: Key.showsWebcamOverlay) }
    }

    public var webcamShape: WebcamShape {
        didSet { defaults.set(webcamShape.rawValue, forKey: Key.webcamShape) }
    }

    public var webcamSize: WebcamSize {
        didSet { defaults.set(webcamSize.rawValue, forKey: Key.webcamSize) }
    }

    /// Where the user last dragged the bubble (panel origin in screen
    /// points); nil means the default corner.
    public var webcamPosition: CGPoint? {
        didSet {
            if let webcamPosition {
                defaults.set(webcamPosition.x, forKey: Key.webcamPositionX)
                defaults.set(webcamPosition.y, forKey: Key.webcamPositionY)
            } else {
                defaults.removeObject(forKey: Key.webcamPositionX)
                defaults.removeObject(forKey: Key.webcamPositionY)
            }
        }
    }

    /// How long capture-history records live (metadata + thumbnails only;
    /// never the user's saved files). Default one week.
    public var historyRetention: HistoryRetention {
        didSet { defaults.set(historyRetention.rawValue, forKey: Key.historyRetention) }
    }

    /// Disk budget for history-owned full images (the editable-history
    /// masters). Past it, the oldest full images are evicted — records and
    /// thumbnails survive, those cells revert to reveal-only. Default 500MB.
    public var historyImageBudgetBytes: Int {
        didSet { defaults.set(historyImageBudgetBytes, forKey: Key.historyImageBudgetBytes) }
    }

    /// GIF export sampling rate. GIF is a preview format; 10 fps reads
    /// smoothly without ballooning the file.
    public var gifFramesPerSecond: Int {
        didSet { defaults.set(gifFramesPerSecond, forKey: Key.gifFramesPerSecond) }
    }

    /// GIF export pixel-width cap; wider sources are downscaled to fit.
    public var gifMaxWidthPixels: Int {
        didSet { defaults.set(gifMaxWidthPixels, forKey: Key.gifMaxWidthPixels) }
    }

    /// The last successful area-capture selection; nil until the first
    /// area capture lands. Backs "Capture Previous Area" — the app layer
    /// validates display fit before re-firing.
    public var lastAreaCaptureRegion: AreaCaptureRegion? {
        didSet {
            if let lastAreaCaptureRegion,
               let data = try? JSONEncoder().encode(lastAreaCaptureRegion) {
                defaults.set(data, forKey: Key.lastAreaCaptureRegion)
            } else {
                defaults.removeObject(forKey: Key.lastAreaCaptureRegion)
            }
        }
    }

    /// The stored preference; applying it via SMAppService is the app
    /// layer's job (settings window, Slice 5).
    public var launchAtLogin: Bool {
        didSet { defaults.set(launchAtLogin, forKey: Key.launchAtLogin) }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let path = defaults.string(forKey: Key.saveLocation) {
            saveLocation = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            saveLocation = Self.defaultSaveLocation
        }
        // A stored template equal to the pre-M1 default is a phantom write
        // (the settings TextField persisted the untouched default), not a
        // user choice — migrate it to the current default.
        let storedTemplate = defaults.string(forKey: Key.fileNamingTemplate)
        if let storedTemplate, storedTemplate != Self.legacyDefaultFileNamingTemplate {
            fileNamingTemplate = storedTemplate
        } else {
            fileNamingTemplate = Self.defaultFileNamingTemplate
        }
        imageFormat = defaults.string(forKey: Key.imageFormat)
            .flatMap(ImageFormat.init(rawValue:)) ?? .png
        retinaScaling = defaults.string(forKey: Key.retinaScaling)
            .flatMap(RetinaScaling.init(rawValue:)) ?? .native
        windowCaptureIncludesShadow =
            defaults.object(forKey: Key.windowCaptureShadow) as? Bool ?? true
        freezesScreenDuringAreaSelection =
            defaults.object(forKey: Key.freezeAreaSelection) as? Bool ?? false
        hidesDesktopIconsDuringCapture =
            defaults.object(forKey: Key.hideDesktopIcons) as? Bool ?? false
        recordsSystemAudio =
            defaults.object(forKey: Key.recordsSystemAudio) as? Bool ?? true
        recordsMicrophone =
            defaults.object(forKey: Key.recordsMicrophone) as? Bool ?? false
        showsClickRipples =
            defaults.object(forKey: Key.showsClickRipples) as? Bool ?? false
        showsKeystrokeOverlay =
            defaults.object(forKey: Key.showsKeystrokeOverlay) as? Bool ?? false
        showsWebcamOverlay =
            defaults.object(forKey: Key.showsWebcamOverlay) as? Bool ?? false
        webcamShape = defaults.string(forKey: Key.webcamShape)
            .flatMap(WebcamShape.init(rawValue:)) ?? .circle
        webcamSize = defaults.string(forKey: Key.webcamSize)
            .flatMap(WebcamSize.init(rawValue:)) ?? .medium
        if let x = defaults.object(forKey: Key.webcamPositionX) as? Double,
           let y = defaults.object(forKey: Key.webcamPositionY) as? Double {
            webcamPosition = CGPoint(x: x, y: y)
        } else {
            webcamPosition = nil
        }
        historyRetention = defaults.string(forKey: Key.historyRetention)
            .flatMap(HistoryRetention.init(rawValue:)) ?? .oneWeek
        historyImageBudgetBytes = defaults.object(forKey: Key.historyImageBudgetBytes) as? Int
            ?? CaptureHistoryStore.defaultFullImageBudgetBytes
        // Non-positive values would break export math (frame delay = 1/fps)
        // — treat them as corrupt, like unknown enum raw values above.
        let gifDefaults = GIFExportSettings()
        let storedFPS = defaults.object(forKey: Key.gifFramesPerSecond) as? Int
        gifFramesPerSecond = (storedFPS ?? 0) > 0 ? storedFPS! : gifDefaults.framesPerSecond
        let storedWidth = defaults.object(forKey: Key.gifMaxWidthPixels) as? Int
        gifMaxWidthPixels = (storedWidth ?? 0) > 0 ? storedWidth! : Int(gifDefaults.maxWidth)
        lastAreaCaptureRegion = defaults.data(forKey: Key.lastAreaCaptureRegion)
            .flatMap { try? JSONDecoder().decode(AreaCaptureRegion.self, from: $0) }
        launchAtLogin = defaults.bool(forKey: Key.launchAtLogin)
    }

    public static var defaultSaveLocation: URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    nonisolated public static let defaultFileNamingTemplate = "TeoShot %Y-%m-%d at %H.%M.%S"

    /// The M0 default (2-digit year), recognized only for migration.
    nonisolated static let legacyDefaultFileNamingTemplate = "TeoShot %y-%m-%d at %H.%M.%S"

    private enum Key {
        static let saveLocation = "settings.saveLocation"
        static let fileNamingTemplate = "settings.fileNamingTemplate"
        static let imageFormat = "settings.imageFormat"
        static let retinaScaling = "settings.retinaScaling"
        static let windowCaptureShadow = "settings.windowCaptureShadow"
        static let freezeAreaSelection = "settings.freezeAreaSelection"
        static let hideDesktopIcons = "settings.hideDesktopIcons"
        static let recordsSystemAudio = "settings.recordsSystemAudio"
        static let recordsMicrophone = "settings.recordsMicrophone"
        static let showsClickRipples = "settings.showsClickRipples"
        static let showsKeystrokeOverlay = "settings.showsKeystrokeOverlay"
        static let showsWebcamOverlay = "settings.showsWebcamOverlay"
        static let webcamShape = "settings.webcamShape"
        static let webcamSize = "settings.webcamSize"
        static let webcamPositionX = "settings.webcamPositionX"
        static let webcamPositionY = "settings.webcamPositionY"
        static let historyRetention = "settings.historyRetention"
        static let historyImageBudgetBytes = "settings.historyImageBudgetBytes"
        static let gifFramesPerSecond = "settings.gifFramesPerSecond"
        static let gifMaxWidthPixels = "settings.gifMaxWidthPixels"
        static let lastAreaCaptureRegion = "settings.lastAreaCaptureRegion"
        static let launchAtLogin = "settings.launchAtLogin"
    }
}
