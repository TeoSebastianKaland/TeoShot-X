import CoreGraphics
import Foundation
import Testing
@testable import TeoShotKit

// MARK: - Fakes

func makeTestImage(width: Int = 4, height: Int = 2) -> CGImage {
    let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    return context.makeImage()!
}

func makeTestResult(kind: CaptureKind = .fullscreen, scale: CGFloat = 2) -> CaptureResult {
    CaptureResult(image: makeTestImage(), scale: scale, displayID: 1, kind: kind)
}

struct FakeCapturable: Capturable {
    let kind: CaptureKind = .fullscreen
    let result: CaptureResult

    func capture() async throws -> CaptureResult { result }
}

struct FailingCapturable: Capturable {
    let kind: CaptureKind = .fullscreen

    func capture() async throws -> CaptureResult {
        throw CaptureError.noDisplayFound
    }
}

/// Suspends inside capture() until the gate opens, so tests can observe the
/// engine mid-capture.
struct GatedCapturable: Capturable {
    let kind: CaptureKind = .fullscreen
    let result: CaptureResult
    let gate: Gate

    func capture() async throws -> CaptureResult {
        await gate.wait()
        return result
    }
}

actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

// MARK: - Tests

@MainActor
struct CaptureEngineTests {
    @Test func passesResultThroughUnchanged() async throws {
        let engine = CaptureEngine()
        let expected = makeTestResult()

        let result = try await engine.perform(FakeCapturable(result: expected))

        #expect(result.image === expected.image)
        #expect(result.kind == expected.kind)
        #expect(result.scale == expected.scale)
        #expect(result.displayID == expected.displayID)
    }

    @Test func propagatesCapturerErrors() async {
        let engine = CaptureEngine()

        await #expect(throws: CaptureError.noDisplayFound) {
            try await engine.perform(FailingCapturable())
        }
    }

    @Test func isCapturingTracksTheCaptureLifetime() async throws {
        let engine = CaptureEngine()
        let gate = Gate()
        #expect(!engine.isCapturing)

        let task = Task {
            try await engine.perform(GatedCapturable(result: makeTestResult(), gate: gate))
        }
        while !engine.isCapturing { await Task.yield() }

        await gate.open()
        _ = try await task.value
        #expect(!engine.isCapturing)
    }

    @Test func rejectsOverlappingCaptures() async throws {
        let engine = CaptureEngine()
        let gate = Gate()

        let first = Task {
            try await engine.perform(GatedCapturable(result: makeTestResult(), gate: gate))
        }
        while !engine.isCapturing { await Task.yield() }

        await #expect(throws: CaptureEngineError.captureAlreadyInProgress) {
            try await engine.perform(FakeCapturable(result: makeTestResult()))
        }

        await gate.open()
        _ = try await first.value
        #expect(!engine.isCapturing)
    }

    @Test func isCapturingResetsAfterAFailedCapture() async {
        let engine = CaptureEngine()

        _ = try? await engine.perform(FailingCapturable())

        #expect(!engine.isCapturing)
    }
}
