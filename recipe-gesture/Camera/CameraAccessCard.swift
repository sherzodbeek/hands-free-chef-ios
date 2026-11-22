import SwiftUI

/// Shown in cooking mode when camera access is denied or restricted: explains why the
/// camera is needed, links to Settings, and reminds the cook that touch still works.
struct CameraAccessCard: View {
    let isRestricted: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Gestures need the camera", systemImage: "hand.raised.slash")
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !isRestricted {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label("Open Settings", systemImage: "gear")
                        .font(.headline)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var message: String {
        if isRestricted {
            return "Camera access is restricted on this iPhone (for example by Screen Time), so hand gestures are off. The buttons below still work."
        }
        return "HandsFree Chef watches for hand gestures with the front camera so you never touch the screen with messy hands. Video stays on this iPhone and is never recorded. Until you allow access, use the buttons below."
    }
}

#Preview {
    VStack {
        CameraAccessCard(isRestricted: false)
        CameraAccessCard(isRestricted: true)
    }
    .padding()
}
