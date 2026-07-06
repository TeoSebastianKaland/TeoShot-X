@preconcurrency import AVFoundation
import Foundation

public enum CameraError: Error, Equatable, Sendable {
    case noDevice
    case notAuthorized
    case configurationFailed
}

/// Camera authorization — its own TCC domain, prompted the first time a
/// recording starts with the webcam bubble enabled.
public enum CameraPermission {
    public static var isAuthorized: Bool {
        AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }

    public static var isDenied: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status == .denied || status == .restricted
    }

    /// Triggers the one-time system prompt when status is undetermined;
    /// resolves immediately with the standing answer otherwise.
    public static func request() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }
}

/// The camera behind the webcam bubble: an AVCaptureSession that renders
/// through AVCaptureVideoPreviewLayer. The bubble is IN the recording by
/// being on screen — there is deliberately no sample-buffer compositing
/// path here.
/// @unchecked: all session mutation is confined to `sessionQueue`.
public final class WebcamFeed: NSObject, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.teokaland.TeoShotX.recording.webcam")
    private var configured = false

    override public init() { super.init() }

    /// The layer the bubble view hosts. Call on the main thread; the layer
    /// renders live once start() succeeds.
    public func makePreviewLayer() -> AVCaptureVideoPreviewLayer {
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        return layer
    }

    public func start() async throws {
        guard CameraPermission.isAuthorized else { throw CameraError.notAuthorized }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [self] in
                do {
                    try configureIfNeeded()
                    session.startRunning()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func stop() async {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [self] in
                if session.isRunning { session.stopRunning() }
                continuation.resume()
            }
        }
    }

    private func configureIfNeeded() throws {
        guard !configured else { return }
        guard let device = AVCaptureDevice.default(for: .video) else {
            throw CameraError.noDevice
        }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { throw CameraError.configurationFailed }
        session.addInput(input)
        configured = true
    }
}
