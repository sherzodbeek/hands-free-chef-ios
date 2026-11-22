import AVFoundation

enum CameraPermission {
    enum Status: Equatable {
        case authorized
        case notDetermined
        case denied
        case restricted
    }

    static var current: Status {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        @unknown default: return .denied
        }
    }

    /// Asks the user if they haven't been asked yet. Returns whether the camera may be used.
    static func requestIfNeeded() async -> Bool {
        switch current {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        case .denied, .restricted:
            return false
        }
    }
}
