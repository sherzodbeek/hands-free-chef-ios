import AVFoundation
import Foundation

nonisolated enum CameraError: LocalizedError, Equatable {
    case noFrontCamera
    case cannotAddInput(String)
    case cannotAddOutput
    case configurationFailed(String)

    var errorDescription: String? {
        switch self {
        case .noFrontCamera:
            return "No front camera is available on this device."
        case .cannotAddInput(let reason):
            return "The front camera could not be opened: \(reason)"
        case .cannotAddOutput:
            return "The camera video output could not be attached."
        case .configurationFailed(let reason):
            return "The camera could not be configured: \(reason)"
        }
    }
}

/// Front camera capture at 640x480, upright (portrait) buffers, 30 fps (or 15 fps when hot).
///
/// Session work happens on `sessionQueue`; sample buffers arrive on `videoQueue`
/// and are handed to `onSampleBuffer`. Late frames are discarded by AVFoundation.
nonisolated final class CameraService: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let nominalFrameRate: Int32 = 30
    static let reducedFrameRate: Int32 = 15
    /// Clockwise rotation that makes the front camera's buffers upright in portrait.
    private static let portraitRotationAngle: CGFloat = 90

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "HandsFreeChef.camera.session")
    private let videoQueue = DispatchQueue(label: "HandsFreeChef.camera.video", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var isConfigured = false

    /// Called on the camera's video queue for every delivered frame. Set before `start`.
    var onSampleBuffer: (@Sendable (CMSampleBuffer) -> Void)?

    /// Configures (once) and starts the session. `completion` runs on the session queue.
    func start(completion: @escaping @Sendable (Result<Void, CameraError>) -> Void) {
        sessionQueue.async { [self] in
            do {
                if !isConfigured {
                    try configure()
                    isConfigured = true
                }
                if !session.isRunning {
                    session.startRunning()
                }
                completion(.success(()))
            } catch let error as CameraError {
                completion(.failure(error))
            } catch {
                completion(.failure(.configurationFailed(error.localizedDescription)))
            }
        }
    }

    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    /// Changes the capture frame rate (e.g. 15 fps when the device is hot).
    func setFrameRate(_ fps: Int32) {
        sessionQueue.async { [self] in
            guard let device else { return }
            do {
                try applyFrameRate(fps, to: device)
            } catch {
                assertionFailure("Could not change frame rate to \(fps): \(error)")
            }
        }
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        onSampleBuffer?(sampleBuffer)
    }

    // MARK: - Configuration

    private func configure() throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            throw CameraError.noFrontCamera
        }
        self.device = device

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        }

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            throw CameraError.cannotAddInput(error.localizedDescription)
        }
        guard session.canAddInput(input) else {
            throw CameraError.cannotAddInput("the session rejected the input")
        }
        session.addInput(input)

        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(videoOutput) else {
            throw CameraError.cannotAddOutput
        }
        session.addOutput(videoOutput)

        if let connection = videoOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(Self.portraitRotationAngle) {
                connection.videoRotationAngle = Self.portraitRotationAngle
            }
            // Keep buffers un-mirrored; the classifier un-mirrors explicitly (GestureConfig.mirrorHorizontally).
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }

        try applyFrameRate(Self.nominalFrameRate, to: device)
    }

    private func applyFrameRate(_ fps: Int32, to device: AVCaptureDevice) throws {
        let supported = device.activeFormat.videoSupportedFrameRateRanges.contains {
            $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate
        }
        guard supported else { return }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        let duration = CMTime(value: 1, timescale: fps)
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }
}
