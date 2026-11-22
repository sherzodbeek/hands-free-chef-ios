import SwiftUI

/// Debug drawing of the detected hand over the (mirrored) camera preview.
/// Low-confidence joints are drawn hollow so you can see what the classifier ignores.
struct HandJointOverlay: View {
    let hand: HandFrame?
    var minimumConfidence: Double = GestureConfig.default.minimumJointConfidence
    /// The preview layer mirrors the front camera, so joints must be flipped to line up.
    var mirrored = true

    var body: some View {
        Canvas { context, size in
            guard let hand else { return }

            var bones = Path()
            for (from, to) in HandJoint.bones {
                guard let a = hand.joints[from], let b = hand.joints[to],
                      a.confidence >= minimumConfidence, b.confidence >= minimumConfidence else { continue }
                bones.move(to: point(a, in: size))
                bones.addLine(to: point(b, in: size))
            }
            context.stroke(bones, with: .color(.green), lineWidth: 2)

            for (joint, value) in hand.joints {
                let center = point(value, in: size)
                let radius: CGFloat = joint == .wrist ? 4 : 3
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                if value.confidence >= minimumConfidence {
                    context.fill(Path(ellipseIn: rect), with: .color(joint == .wrist ? .yellow : .red))
                } else {
                    context.stroke(Path(ellipseIn: rect), with: .color(.gray), lineWidth: 1)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func point(_ joint: JointPoint, in size: CGSize) -> CGPoint {
        let x = mirrored ? 1 - joint.x : joint.x
        return CGPoint(x: x * size.width, y: (1 - joint.y) * size.height)
    }
}
