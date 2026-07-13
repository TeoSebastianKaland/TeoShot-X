import Foundation
import Observation
import Testing
@testable import TeoShotKit

@MainActor
struct SettingsStoreTests {
    private func freshSuite(_ name: String) -> UserDefaults {
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        return suite
    }

    @Test func sensibleDefaultsOnFirstRun() {
        let store = SettingsStore(defaults: freshSuite("SettingsDefaultsTest"))

        #expect(store.saveLocation == SettingsStore.defaultSaveLocation)
        #expect(store.saveLocation.lastPathComponent == "Desktop")
        #expect(store.fileNamingTemplate == SettingsStore.defaultFileNamingTemplate)
        #expect(store.imageFormat == .png)
        #expect(store.retinaScaling == .native)
        #expect(store.windowCaptureIncludesShadow == true)
        #expect(store.freezesScreenDuringAreaSelection == false)
        #expect(store.hidesDesktopIconsDuringCapture == false)
        #expect(store.showsClickRipples == false)
        #expect(store.showsKeystrokeOverlay == false)
        #expect(store.recordsSystemAudio == true)
        #expect(store.recordsMicrophone == false)
        #expect(store.historyRetention == .oneWeek)
        #expect(store.historyImageBudgetBytes == CaptureHistoryStore.defaultFullImageBudgetBytes)
        #expect(store.gifFramesPerSecond == 10)
        #expect(store.gifMaxWidthPixels == 640)
        #expect(store.launchAtLogin == false)
    }

    @Test func gifExportSettingsRoundTrip() {
        let suiteName = "SettingsGIFRoundTripTest"
        let suite = freshSuite(suiteName)

        let first = SettingsStore(defaults: suite)
        first.gifFramesPerSecond = 15
        first.gifMaxWidthPixels = 320

        let second = SettingsStore(defaults: UserDefaults(suiteName: suiteName)!)
        #expect(second.gifFramesPerSecond == 15)
        #expect(second.gifMaxWidthPixels == 320)

        suite.removePersistentDomain(forName: suiteName)
    }

    @Test func nonPositiveGIFValuesFallBackToDefaults() {
        let suiteName = "SettingsGIFCorruptTest"
        let suite = freshSuite(suiteName)
        suite.set(0, forKey: "settings.gifFramesPerSecond")
        suite.set(-640, forKey: "settings.gifMaxWidthPixels")

        let store = SettingsStore(defaults: suite)
        #expect(store.gifFramesPerSecond == 10)
        #expect(store.gifMaxWidthPixels == 640)

        suite.removePersistentDomain(forName: suiteName)
    }

    @Test func webcamDefaultsAndRoundTrip() {
        let suiteName = "SettingsWebcamTest"
        let suite = freshSuite(suiteName)

        let store = SettingsStore(defaults: suite)
        #expect(store.showsWebcamOverlay == false)
        #expect(store.webcamShape == .circle)
        #expect(store.webcamSize == .medium)
        #expect(store.webcamPosition == nil)

        store.showsWebcamOverlay = true
        store.webcamShape = .roundedRectangle
        store.webcamSize = .large
        store.webcamPosition = CGPoint(x: 123, y: 456)

        let second = SettingsStore(defaults: UserDefaults(suiteName: suiteName)!)
        #expect(second.showsWebcamOverlay == true)
        #expect(second.webcamShape == .roundedRectangle)
        #expect(second.webcamSize == .large)
        #expect(second.webcamPosition == CGPoint(x: 123, y: 456))

        // Clearing the position falls back to the default corner.
        second.webcamPosition = nil
        let third = SettingsStore(defaults: UserDefaults(suiteName: suiteName)!)
        #expect(third.webcamPosition == nil)

        suite.removePersistentDomain(forName: suiteName)
    }

    @Test func audioPreferencesRoundTrip() {
        let suiteName = "SettingsAudioRoundTripTest"
        let suite = freshSuite(suiteName)

        let first = SettingsStore(defaults: suite)
        first.recordsSystemAudio = false
        first.recordsMicrophone = true

        let second = SettingsStore(defaults: UserDefaults(suiteName: suiteName)!)
        #expect(second.recordsSystemAudio == false)
        #expect(second.recordsMicrophone == true)

        suite.removePersistentDomain(forName: suiteName)
    }

    @Test func valuesRoundTripThroughUserDefaults() {
        let suiteName = "SettingsRoundTripTest"
        let suite = freshSuite(suiteName)

        let first = SettingsStore(defaults: suite)
        first.saveLocation = URL(fileURLWithPath: "/Users/test/Captures", isDirectory: true)
        first.fileNamingTemplate = "Shot %H%M%S"
        first.imageFormat = .jpeg
        first.retinaScaling = .downscaled1x
        first.windowCaptureIncludesShadow = false
        first.launchAtLogin = true

        // A second store over the same suite sees the persisted values.
        let second = SettingsStore(defaults: UserDefaults(suiteName: suiteName)!)
        #expect(second.saveLocation.path == "/Users/test/Captures")
        #expect(second.fileNamingTemplate == "Shot %H%M%S")
        #expect(second.imageFormat == .jpeg)
        #expect(second.retinaScaling == .downscaled1x)
        #expect(second.windowCaptureIncludesShadow == false)
        #expect(second.launchAtLogin == true)

        suite.removePersistentDomain(forName: suiteName)
    }

    @Test func corruptStoredValuesFallBackToDefaults() {
        let suiteName = "SettingsCorruptTest"
        let suite = freshSuite(suiteName)
        suite.set("webp?!", forKey: "settings.imageFormat")
        suite.set("4x", forKey: "settings.retinaScaling")

        let store = SettingsStore(defaults: suite)
        #expect(store.imageFormat == .png)
        #expect(store.retinaScaling == .native)

        suite.removePersistentDomain(forName: suiteName)
    }

    @Test func storedLegacyDefaultTemplateMigratesToCurrentDefault() {
        let suiteName = "SettingsLegacyTemplateTest"
        let suite = freshSuite(suiteName)
        suite.set(SettingsStore.legacyDefaultFileNamingTemplate, forKey: "settings.fileNamingTemplate")

        let store = SettingsStore(defaults: suite)
        #expect(store.fileNamingTemplate == SettingsStore.defaultFileNamingTemplate)

        suite.removePersistentDomain(forName: suiteName)
    }

    @Test func storedCustomTemplateSurvivesMigration() {
        let suiteName = "SettingsCustomTemplateTest"
        let suite = freshSuite(suiteName)
        suite.set("Shot %y!", forKey: "settings.fileNamingTemplate")

        let store = SettingsStore(defaults: suite)
        #expect(store.fileNamingTemplate == "Shot %y!")

        suite.removePersistentDomain(forName: suiteName)
    }

    @Test func lastAreaCaptureRegionRoundTripAndClear() {
        let suiteName = "SettingsAreaRegionTest"
        let suite = freshSuite(suiteName)

        let first = SettingsStore(defaults: suite)
        #expect(first.lastAreaCaptureRegion == nil)
        let region = AreaCaptureRegion(
            displayID: 69734662,
            sourceRect: CGRect(x: 120, y: 80, width: 640, height: 400)
        )
        first.lastAreaCaptureRegion = region

        let second = SettingsStore(defaults: UserDefaults(suiteName: suiteName)!)
        #expect(second.lastAreaCaptureRegion == region)

        second.lastAreaCaptureRegion = nil
        let third = SettingsStore(defaults: UserDefaults(suiteName: suiteName)!)
        #expect(third.lastAreaCaptureRegion == nil)

        suite.removePersistentDomain(forName: suiteName)
    }

    @Test func corruptStoredRegionFallsBackToNil() {
        let suiteName = "SettingsAreaRegionCorruptTest"
        let suite = freshSuite(suiteName)
        suite.set(Data("not json".utf8), forKey: "settings.lastAreaCaptureRegion")

        let store = SettingsStore(defaults: suite)
        #expect(store.lastAreaCaptureRegion == nil)

        suite.removePersistentDomain(forName: suiteName)
    }

    @Test func areaRegionFitsCheck() {
        let display = CGSize(width: 1512, height: 982)
        func region(_ rect: CGRect) -> AreaCaptureRegion {
            AreaCaptureRegion(displayID: 1, sourceRect: rect)
        }
        // Interior and exact-fit rects pass.
        #expect(region(CGRect(x: 100, y: 100, width: 400, height: 300)).fits(inDisplaySizePoints: display))
        #expect(region(CGRect(x: 0, y: 0, width: 1512, height: 982)).fits(inDisplaySizePoints: display))
        // Any overhang, negative origin, or empty rect refuses.
        #expect(!region(CGRect(x: 1200, y: 100, width: 400, height: 300)).fits(inDisplaySizePoints: display))
        #expect(!region(CGRect(x: 100, y: 900, width: 100, height: 100)).fits(inDisplaySizePoints: display))
        #expect(!region(CGRect(x: -10, y: 10, width: 100, height: 100)).fits(inDisplaySizePoints: display))
        #expect(!region(CGRect(x: 10, y: 10, width: 0, height: 100)).fits(inDisplaySizePoints: display))
    }

    @Test func mutationsAreObservable() async {
        let store = SettingsStore(defaults: freshSuite("SettingsObservationTest"))

        await confirmation("onChange fires for imageFormat") { changed in
            withObservationTracking {
                _ = store.imageFormat
            } onChange: {
                changed()
            }
            store.imageFormat = .jpeg
        }
        #expect(store.imageFormat == .jpeg)
    }
}
