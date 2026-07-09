import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

/// What a recording points at. Region rects are display-local, top-left
/// origin, in points — the same space the still capturers use.
public enum RecordingTarget: Equatable, Sendable {
    case display(CGDirectDisplayID)
    case window(CGWindowID)
    case region(displayID: CGDirectDisplayID, rect: CGRect)
}

/// The production FrameSource: an SCStream delivering screen frames and,
/// when asked, system (application) audio on the same stream clock. All
/// ScreenCaptureKit contact for recording lives here.
/// @unchecked: handlers are set before start() and frozen after; stream is
/// only touched from start()/stop(); the stopped-report flag has its own lock.
public final class SCStreamFrameSource: NSObject, FrameSource, SCStreamOutput, SCStreamDelegate,
    @unchecked Sendable {
    public var handler: (@Sendable (CMSampleBuffer) -> Void)?
    public var systemAudioHandler: (@Sendable (CMSampleBuffer) -> Void)?
    /// Fires when the stream dies on its own — the target window closed,
    /// its display unplugged — so the owner can stop-and-deliver instead of
    /// silently recording dead air. Set before start() and frozen after,
    /// same contract as `handler`. Never fires for an intentional stop(),
    /// and at most once.
    public var onStopped: (@Sendable (Error?) -> Void)?

    private let target: RecordingTarget
    private let framesPerSecond: Int
    private let capturesSystemAudio: Bool
    private let excludedWindowIDs: [CGWindowID]
    private let hidesDesktopIcons: Bool
    private let pixelFormat: OSType?
    private let showsCursor: Bool
    private var stream: SCStream?
    private let outputQueue = DispatchQueue(label: "com.teokaland.TeoShotX.recording.frames")
    private let audioQueue = DispatchQueue(label: "com.teokaland.TeoShotX.recording.audio")
    /// Guards `didReportStop`: the delegate callback arrives on an SCK
    /// queue while stop() runs elsewhere, and both race to settle whether
    /// a stop report is still due.
    private let stopLock = NSLock()
    private var didReportStop = false

    /// `pixelFormat`: nil keeps SCK's default (YCbCr — what the H.264
    /// recording encoder wants); consumers that read pixels directly
    /// (scroll stitching) request kCVPixelFormatType_32BGRA.
    public init(
        target: RecordingTarget,
        framesPerSecond: Int = 30,
        capturesSystemAudio: Bool = false,
        excludedWindowIDs: [CGWindowID] = [],
        hidesDesktopIcons: Bool = false,
        pixelFormat: OSType? = nil,
        showsCursor: Bool = true
    ) {
        self.target = target
        self.framesPerSecond = framesPerSecond
        self.capturesSystemAudio = capturesSystemAudio
        self.excludedWindowIDs = excludedWindowIDs
        self.hidesDesktopIcons = hidesDesktopIcons
        self.pixelFormat = pixelFormat
        self.showsCursor = showsCursor
    }

    public func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true
        )
        let configuration = SCStreamConfiguration()
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(framesPerSecond))
        // Recordings want the cursor; scroll stitching must NOT — a
        // stationary cursor composited into moving content contaminates
        // rows and defeats exact overlap matching.
        configuration.showsCursor = showsCursor
        configuration.queueDepth = 6
        if let pixelFormat {
            configuration.pixelFormat = pixelFormat
        }
        if capturesSystemAudio {
            configuration.capturesAudio = true
        }

        let filter: SCContentFilter
        switch target {
        case .display(let displayID), .region(let displayID, _):
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw CaptureError.noDisplayFound
            }
            let excluded = content.windows.filter {
                excludedWindowIDs.contains($0.windowID)
                    || (hidesDesktopIcons && DesktopIconWindows.isDesktopIconWindow(
                        ownerBundleID: $0.owningApplication?.bundleIdentifier,
                        windowLayer: $0.windowLayer))
            }
            filter = SCContentFilter(display: display, excludingWindows: excluded)
            let scale = CGFloat(filter.pointPixelScale)
            if case .region(_, let rect) = target {
                configuration.sourceRect = rect
                configuration.width = Int(rect.width * scale)
                configuration.height = Int(rect.height * scale)
            } else {
                configuration.width = Int(CGFloat(display.width) * scale)
                configuration.height = Int(CGFloat(display.height) * scale)
            }
        case .window(let windowID):
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                throw CaptureError.windowNotFound
            }
            filter = SCContentFilter(desktopIndependentWindow: window)
            let scale = CGFloat(filter.pointPixelScale)
            configuration.width = Int(filter.contentRect.width * scale)
            configuration.height = Int(filter.contentRect.height * scale)
        }

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
        if capturesSystemAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }
        try await stream.startCapture()
        self.stream = stream
    }

    public func stop() async {
        // An intentional stop settles the report first, so a delegate
        // callback provoked by our own stopCapture() can't fire onStopped.
        _ = settleStopReport()
        guard let stream else { return }
        try? await stream.stopCapture()
        self.stream = nil
    }

    /// SCK announces spontaneous stream death here (target window closed,
    /// display unplugged). Routed through handleStreamStopped so the
    /// plumbing is testable without a real SCStream.
    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        handleStreamStopped(error)
    }

    /// Fires onStopped at most once, and never once an intentional stop()
    /// has settled the report.
    func handleStreamStopped(_ error: Error?) {
        guard settleStopReport() else { return }
        onStopped?(error)
    }

    /// Settles the one stop report; returns whether it was still unclaimed.
    /// Synchronous so the async stop() can use the lock legally.
    private func settleStopReport() -> Bool {
        stopLock.lock()
        defer { stopLock.unlock() }
        let wasUnclaimed = !didReportStop
        didReportStop = true
        return wasUnclaimed
    }

    public func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        switch type {
        case .audio:
            guard sampleBuffer.isValid else { return }
            systemAudioHandler?(sampleBuffer)
        case .screen:
            guard sampleBuffer.isValid,
                  CMSampleBufferGetImageBuffer(sampleBuffer) != nil,
                  isCompleteFrame(sampleBuffer)
            else { return }
            handler?(sampleBuffer)
        default:
            return
        }
    }

    /// SCK emits idle/blank status frames; only complete ones carry pixels.
    private func isCompleteFrame(_ buffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            buffer, createIfNecessary: false
        ) as? [[SCStreamFrameInfo: Any]],
            let statusRaw = attachments.first?[.status] as? Int,
            let status = SCFrameStatus(rawValue: statusRaw)
        else { return false }
        return status == .complete
    }
}
