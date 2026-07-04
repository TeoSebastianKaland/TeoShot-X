import Foundation
import Observation

/// Drives the status item's label. `flash()` gives visible feedback that a
/// global hotkey was received; while a recording runs the label switches to
/// a stop glyph + elapsed timer fed by the RecordingController's ticker.
@Observable @MainActor
final class MenuBarState {
    struct RecordingIndicator: Equatable {
        var elapsed: TimeInterval
        var isPaused: Bool
    }

    private(set) var isFlashing = false
    private(set) var recording: RecordingIndicator?
    private var resetTask: Task<Void, Never>?

    func flash() {
        resetTask?.cancel()
        isFlashing = true
        resetTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            isFlashing = false
        }
    }

    func updateRecording(elapsed: TimeInterval, isPaused: Bool) {
        recording = RecordingIndicator(elapsed: elapsed, isPaused: isPaused)
    }

    func clearRecording() {
        recording = nil
    }
}
