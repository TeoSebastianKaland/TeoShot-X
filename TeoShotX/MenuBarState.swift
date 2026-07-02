import Observation

/// Drives the status item's icon. `flash()` gives visible feedback that a
/// global hotkey was received — the M0 stand-in for the real capture action.
@Observable @MainActor
final class MenuBarState {
    private(set) var isFlashing = false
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
}
