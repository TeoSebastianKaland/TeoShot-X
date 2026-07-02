import CoreGraphics
import Foundation

/// Reads the *current* Screen Recording TCC grant, bypassing this process's
/// cached view of it.
///
/// Why this exists: `CGPreflightScreenCaptureAccess()` reflects the process's
/// effective capture session, which macOS fixes at launch — a grant or
/// revocation made in System Settings while the app runs is invisible to the
/// running process (verified empirically on macOS 26). A freshly spawned
/// process does read the TCC database fresh.
public protocol ScreenRecordingProbing: Sendable {
    func effectiveGrant() async -> Bool
}

/// Probe-mode entry point support. The app's `main` calls
/// `handleIfRequested()` first; when launched with `--tcc-probe` the process
/// prints the preflight verdict and exits before any UI code runs.
public enum TCCProbe {
    public static let argument = "--tcc-probe"

    /// Returns true if this invocation was a probe; the caller must then
    /// return from main without starting the app.
    public static func handleIfRequested() -> Bool {
        guard CommandLine.arguments.contains(argument) else { return false }
        print(CGPreflightScreenCaptureAccess() ? "granted" : "denied")
        return true
    }
}

/// Spawns our own executable in probe mode. The child is attributed to the
/// app bundle's TCC identity, so its (launch-fresh) preflight answers for
/// the app itself.
public struct ChildProcessScreenRecordingProber: ScreenRecordingProbing {
    private let executable: URL

    public init?(executable: URL? = Bundle.main.executableURL) {
        guard let executable else { return nil }
        self.executable = executable
    }

    public func effectiveGrant() async -> Bool {
        let executable = executable
        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = executable
            process.arguments = [TCCProbe.argument]
            let stdout = Pipe()
            process.standardOutput = stdout
            process.terminationHandler = { _ in
                let data = stdout.fileHandleForReading.readDataToEndOfFile()
                let verdict = String(data: data, encoding: .utf8) ?? ""
                continuation.resume(returning: verdict.contains("granted"))
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: false)
            }
        }
    }
}
