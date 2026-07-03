/// The capture strategies the engine knows about. Recording kinds join in M3.
public enum CaptureKind: String, Codable, Sendable, CaseIterable {
    case area
    case window
    case fullscreen
}
