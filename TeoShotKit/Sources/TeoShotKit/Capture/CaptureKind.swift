/// The capture strategies the engine knows about.
public enum CaptureKind: String, Codable, Sendable, CaseIterable {
    case area
    case window
    case fullscreen
    case scrolling
}
