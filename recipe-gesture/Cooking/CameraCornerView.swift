import AVFoundation
import SwiftUI

/// Small front-camera preview in the corner of cooking mode. The border turns green
/// while a hand is detected, so the cook knows the app can see them.
struct CameraCornerView: View {
    let tracking: HandTrackingMonitor
    /// nil until hand tracking has started.
    let session: AVCaptureSession?
    let showPreview: Bool
    let showJoints: Bool

    private static let size = CGSize(width: 96, height: 128) // 3:4, same as the 480x640 buffer

    var body: some View {
        ZStack {
            switch tracking.cameraStatus {
            case .running:
                if showPreview, let session {
                    CameraPreviewView(session: session)
                    if showJoints {
                        HandJointOverlay(hand: tracking.latestHand)
                    }
                } else {
                    statusIcon("hand.raised", text: tracking.latestHand == nil ? "Watching" : "Hand seen")
                }
            case .off, .starting:
                ProgressView()
            case .denied, .restricted:
                statusIcon("video.slash", text: "No camera access")
            case .unavailable:
                statusIcon("video.slash", text: "Camera unavailable")
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(tracking.latestHand == nil ? Color.secondary.opacity(0.4) : Color.green, lineWidth: 3)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func statusIcon(_ systemImage: String, text: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title2)
            Text(text)
                .font(.caption2)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .padding(6)
    }

    private var accessibilityText: String {
        switch tracking.cameraStatus {
        case .running: return tracking.latestHand == nil ? "Camera on, no hand detected" : "Camera on, hand detected"
        case .off, .starting: return "Camera starting"
        case .denied, .restricted: return "Camera access denied"
        case .unavailable(let message): return message
        }
    }
}
