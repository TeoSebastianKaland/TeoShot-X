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
        #expect(store.recordsSystemAudio == true)
        #expect(store.recordsMicrophone == false)
        #expect(store.launchAtLogin == false)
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
