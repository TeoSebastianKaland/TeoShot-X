import Foundation

/// App version as shipped in the bundle. Single source of truth is
/// MARKETING_VERSION in the Xcode project; nothing else hardcodes a version.
enum AppInfo {
    static let marketingVersion =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
}
