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

/// The production FrameSource: an SCStream delivering screen frames.
/// All ScreenCaptureKit contact for recording lives here.
/// @unchecked: handler is set before start() and frozen after; stream is
/// only touched from start()/stop().
public final class SCStreamFrameSource: NSObject, FrameSource, SCStreamOutput, @unchecked Sendable {
    public var handler: (@Sendable (CMSampleBuffer) -> Void)?

    private let target: RecordingTarget
    private let framesPerSecond: Int
    private let excludedWindowIDs: [CGWindowID]
    private var stream: SCStream?
    private let outputQueue = DispatchQueue(label: "com.teokaland.TeoShotX.recording.frames")

    public init(
        target: RecordingTarget,
        framesPerSecond: Int = 30,
        excludedWindowIDs: [CGWindowID] = []
    ) {
        self.target = target
        self.framesPerSecond = framesPerSecond
        self.excludedWindowIDs = excludedWindowIDs
    }

    public func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true
        )
        let configuration = SCStreamConfiguration()
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(framesPerSecond))
        configuration.showsCursor = true
        configuration.queueDepth = 6

        let filter: SCContentFilter
        switch target {
        case .display(let displayID), .region(let displayID, _):
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw CaptureError.noDisplayFound
            }
            let excluded = content.windows.filter { excludedWindowIDs.contains($0.windowID) }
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

        let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
        try await stream.startCapture()
        self.stream = stream
    }

    public func stop() async {
        guard let stream else { return }
        try? await stream.stopCapture()
        self.stream = nil
    }

    public func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen,
              sampleBuffer.isValid,
              CMSampleBufferGetImageBuffer(sampleBuffer) != nil,
              isCompleteFrame(sampleBuffer)
        else { return }
        handler?(sampleBuffer)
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
