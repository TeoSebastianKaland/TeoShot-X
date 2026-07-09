import AppKit
import Observation
import OSLog
import TeoShotKit

/// m:ss for the menu-bar timer and the video card badge.
enum RecordingTimeFormat {
    static func minutesSeconds(_ interval: TimeInterval) -> String {
        let total = Int(interval.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Owns the lifetime of the active screen recording: the session, the
/// menu-bar indicator ticker, and delivery of the finished file. One
/// recording at a time; the still-capture pipeline stays available
/// alongside it.
@Observable @MainActor
final class RecordingController {
    /// True from successful start until stop/failure — paused included.
    private(set) var isRecording = false
    private(set) var isPaused = false

    /// Set by the app delegate; receives the finished recording.
    var deliver: ((RecordingResult) -> Void)?

    /// Set by the app delegate; fires after a recording auto-stopped
    /// because its stream died (target window closed, display unplugged).
    /// The finished partial file has already gone through `deliver`.
    var streamDied: ((RecordingTarget) -> Void)?

    private let menuBar: MenuBarState
    private let webcam: WebcamOverlayController?
    private let inputOverlay: InputOverlayController?
    private var session: RecordingSession?
    private var ticker: Task<Void, Never>?
    private let log = Logger(subsystem: "com.teokaland.TeoShotX", category: "recording")

    init(
        menuBar: MenuBarState,
        webcam: WebcamOverlayController? = nil,
        inputOverlay: InputOverlayController? = nil
    ) {
        self.menuBar = menuBar
        self.webcam = webcam
        self.inputOverlay = inputOverlay
    }

    func start(
        target: RecordingTarget,
        excludedWindowIDs: [CGWindowID] = [],
        systemAudio: Bool = false,
        microphone: Bool = false,
        showWebcam: Bool = false,
        hidesDesktopIcons: Bool = false,
        showClicks: Bool = false,
        showKeystrokes: Bool = false
    ) async {
        guard session == nil else { return }
        let frameSource = SCStreamFrameSource(
            target: target,
            capturesSystemAudio: systemAudio,
            excludedWindowIDs: excludedWindowIDs,
            hidesDesktopIcons: hidesDesktopIcons
        )
        // Stream death (window closed, display unplugged) auto-stops the
        // recording and delivers what was captured — never silent dead air.
        frameSource.onStopped = { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                self.log.warning("stream died mid-recording (\(String(describing: error))); auto-stopping")
                await self.stop()
                self.streamDied?(target)
            }
        }
        let micSource = microphone ? AVCaptureMicrophoneSource() : nil
        let session = RecordingSession(
            source: frameSource,
            includesSystemAudio: systemAudio,
            micSource: micSource
        )
        self.session = session
        do {
            try await session.start()
        } catch {
            log.error("recording start failed: \(error)")
            await session.discard()
            self.session = nil
            return
        }
        isRecording = true
        isPaused = false
        if showWebcam {
            webcam?.show()
        }
        inputOverlay?.start(showClicks: showClicks, showKeystrokes: showKeystrokes)
        startTicker()
    }

    func togglePause() {
        guard let session else { return }
        do {
            if session.state == .paused {
                try session.resume()
            } else {
                try session.pause()
            }
        } catch {
            log.error("pause toggle failed: \(error)")
        }
        isPaused = session.state == .paused
        refreshIndicator()
    }

    func stop() async {
        guard let session,
              session.state == .recording || session.state == .paused else { return }
        // Read before stop(): this is the number the menu bar was showing.
        let displayedElapsed = session.elapsed
        // The bubble and input overlays leave with the recording — they
        // exist to be recorded.
        webcam?.hide()
        inputOverlay?.stop()
        endTicker()
        do {
            let result = try await session.stop()
            // The menu timer reads the same retimed timeline the file gets;
            // more than half a second apart means that invariant broke.
            assert(abs(displayedElapsed - result.duration) < 0.5,
                   "menu elapsed drifted from file duration")
            log.info("""
            recording stopped: displayed \(displayedElapsed, format: .fixed(precision: 3))s, \
            file \(result.duration, format: .fixed(precision: 3))s, \
            \(result.frameCount) frames
            """)
            deliver?(result)
        } catch {
            log.error("recording stop failed: \(error)")
            await session.discard()
        }
        self.session = nil
        isRecording = false
        isPaused = false
    }

    private func startTicker() {
        refreshIndicator()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                self.refreshIndicator()
            }
        }
    }

    private func endTicker() {
        ticker?.cancel()
        ticker = nil
        menuBar.clearRecording()
    }

    private func refreshIndicator() {
        guard let session else { return }
        menuBar.updateRecording(elapsed: session.elapsed, isPaused: session.state == .paused)
    }
}
