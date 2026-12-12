import AVFoundation
import ImageIO
import Foundation
import os

/// One processed camera frame.
nonisolated struct FrameSample: Sendable {
    let hand: HandFrame?
    /// Presentation time of the frame, seconds (monotonic).
    let timestamp: TimeInterval
    /// Time spent in Vision for this frame.
    let latencyMs: Double
    /// Frames dropped because Vision was still busy, since `start`.
    let droppedFrames: Int
    /// The camera's own scene-brightness estimate (EXIF BrightnessValue, APEX Bv), if reported.
    /// Roughly: below 0 is a dark room, 2–4 a lit kitchen, above 7 daylight.
    var sceneBrightness: Double? = nil
}

/// Moves a sample buffer from the camera queue to the Vision queue. Safe because the
/// buffer is only read, and only by the Vision queue once handed off.
private nonisolated struct SampleBufferHandOff: @unchecked Sendable {
    let buffer: CMSampleBuffer
}

nonisolated enum HandTrackingEvent: Sendable {
    case started
    case frame(FrameSample)
    case gesture(RecognizedGesture)
    case frameRateChanged(Int32)
    case failed(String)
}

/// Camera → Vision → GestureClassifier, off the main thread, published as an `AsyncStream`.
///
/// ## How the pipeline works
///
/// A **producer–consumer pipeline with "drop when busy" back-pressure**:
///
/// 1. `CameraService` produces a 640×480 frame about every 33 ms on its video queue.
/// 2. `enqueue(_:)` checks a lock-protected `isVisionBusy` flag. If Vision is still working on
///    the previous frame, the new frame is **dropped** (and counted), never queued. Queuing would
///    make the app react to ever older frames; dropping keeps latency to one frame.
/// 3. Otherwise the frame goes to `visionQueue` (a background serial queue), where
///    `process(_:)` runs `HandPoseDetector` (Vision) and then `GestureClassifier`.
/// 4. Results are published as `HandTrackingEvent`s on an `AsyncStream`; `CookingView` reads
///    them on the main actor with `for await`. Nothing heavy ever runs on the main thread.
/// 5. When `ProcessInfo.thermalState` becomes `.serious` or `.critical`, the camera drops to
///    15 fps and the classifier is rebuilt with a rescaled hold-frame count, so a hold still
///    takes about 0.4 s.
nonisolated final class HandTrackingPipeline: @unchecked Sendable {
    let camera = CameraService()

    private let detector = HandPoseDetector()
    private let baseConfig: GestureConfig
    /// Only touched on `visionQueue`.
    private var classifier: GestureClassifier
    private let visionQueue = DispatchQueue(label: "HandsFreeChef.vision", qos: .userInitiated)
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(config: GestureConfig = .default) {
        baseConfig = config
        classifier = GestureClassifier(config: config)
    }

    private struct State {
        var isVisionBusy = false
        var droppedFrames = 0
        /// Incremented on every `start`, so a late termination of an old stream
        /// cannot stop a newer session.
        var generation = 0
        var continuation: AsyncStream<HandTrackingEvent>.Continuation?
        var thermalObserver: NSObjectProtocol?
    }

    /// Starts the camera and returns the event stream. Cancelling the consuming task
    /// (or calling `stop`) ends the stream and stops the camera.
    func start() -> AsyncStream<HandTrackingEvent> {
        stop()

        let (stream, continuation) = AsyncStream.makeStream(of: HandTrackingEvent.self, bufferingPolicy: .bufferingNewest(64))
        let generation = state.withLock { state -> Int in
            state.generation += 1
            state.continuation = continuation
            state.droppedFrames = 0
            state.isVisionBusy = false
            return state.generation
        }
        continuation.onTermination = { [weak self] _ in
            self?.stop(generation: generation)
        }

        camera.onSampleBuffer = { [weak self] buffer in
            self?.enqueue(buffer)
        }
        camera.start { [weak self] result in
            switch result {
            case .success:
                self?.emit(.started)
                self?.applyThermalState(ProcessInfo.processInfo.thermalState)
            case .failure(let error):
                self?.emit(.failed(error.localizedDescription))
            }
        }
        observeThermalState()
        return stream
    }

    /// Stops the camera and finishes the current stream.
    func stop() {
        stop(generation: nil)
    }

    private func stop(generation: Int?) {
        let taken = state.withLock { state -> (AsyncStream<HandTrackingEvent>.Continuation?, NSObjectProtocol?)? in
            if let generation, generation != state.generation { return nil }
            defer {
                state.continuation = nil
                state.thermalObserver = nil
            }
            return (state.continuation, state.thermalObserver)
        }
        guard let (continuation, observer) = taken else { return }
        camera.stop()
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        continuation?.finish()
    }

    // MARK: - Frames

    private func enqueue(_ sampleBuffer: CMSampleBuffer) {
        let accepted = state.withLock { state -> Bool in
            if state.isVisionBusy {
                state.droppedFrames += 1
                return false
            }
            state.isVisionBusy = true
            return true
        }
        guard accepted else { return }

        let handOff = SampleBufferHandOff(buffer: sampleBuffer)
        visionQueue.async { [self] in
            defer { state.withLock { $0.isVisionBusy = false } }
            process(handOff.buffer)
        }
    }

    /// Runs on `visionQueue`.
    private func process(_ sampleBuffer: CMSampleBuffer) {
        let detection: HandDetection
        do {
            detection = try detector.detect(in: sampleBuffer)
        } catch {
            emit(.failed("Hand pose detection failed: \(error.localizedDescription)"))
            return
        }
        let dropped = state.withLock { $0.droppedFrames }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        emit(.frame(FrameSample(
            hand: detection.hand,
            timestamp: timestamp,
            latencyMs: detection.latencyMs,
            droppedFrames: dropped,
            sceneBrightness: Self.sceneBrightness(of: sampleBuffer)
        )))
        if let gesture = classifier.process(detection.hand) {
            emit(.gesture(gesture))
        }
    }

    private func emit(_ event: HandTrackingEvent) {
        let continuation = state.withLock { $0.continuation }
        continuation?.yield(event)
    }

    // MARK: - Thermal throttling

    private func observeThermalState() {
        let observer = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.applyThermalState(ProcessInfo.processInfo.thermalState)
        }
        state.withLock { $0.thermalObserver = observer }
    }

    private func applyThermalState(_ thermalState: ProcessInfo.ThermalState) {
        let fps = Self.frameRate(for: thermalState)
        camera.setFrameRate(fps)
        // Keep static holds at the same duration when the frame rate drops.
        let config = baseConfig.adjusted(forFrameRate: Double(fps))
        visionQueue.async { [self] in
            if classifier.config != config {
                classifier = GestureClassifier(config: config)
            }
        }
        emit(.frameRateChanged(fps))
    }

    /// Reads the camera's exposure metadata. Auto-exposure hides how dark a room is in the
    /// pixels themselves, but the camera still reports the measured scene brightness.
    static func sceneBrightness(of sampleBuffer: CMSampleBuffer) -> Double? {
        guard let attachments = CMCopyDictionaryOfAttachments(allocator: nil, target: sampleBuffer, attachmentMode: kCMAttachmentMode_ShouldPropagate) as? [String: Any],
              let exif = attachments[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let value = exif[kCGImagePropertyExifBrightnessValue as String] as? Double else { return nil }
        return value
    }

    static func frameRate(for thermalState: ProcessInfo.ThermalState) -> Int32 {
        switch thermalState {
        case .serious, .critical:
            return CameraService.reducedFrameRate
        case .nominal, .fair:
            return CameraService.nominalFrameRate
        @unknown default:
            return CameraService.reducedFrameRate
        }
    }
}
