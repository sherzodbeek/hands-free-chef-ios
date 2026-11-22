import Foundation

/// The 21 hand joints Vision reports. Kept independent of Vision so the gesture
/// classifier and its tests never import Vision.
nonisolated enum HandJoint: String, CaseIterable, Sendable {
    case wrist
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip

    /// Fingertip/PIP pairs for the four fingers used by the open-palm and fist rules.
    static let fingerTipsAndPIPs: [(tip: HandJoint, pip: HandJoint)] = [
        (.indexTip, .indexPIP),
        (.middleTip, .middlePIP),
        (.ringTip, .ringPIP),
        (.littleTip, .littlePIP),
    ]

    /// Joints averaged to get a stable hand centre.
    static let centerJoints: [HandJoint] = [.wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP]

    /// Line segments for drawing a hand skeleton.
    static let bones: [(HandJoint, HandJoint)] = [
        (.wrist, .thumbCMC), (.thumbCMC, .thumbMP), (.thumbMP, .thumbIP), (.thumbIP, .thumbTip),
        (.wrist, .indexMCP), (.indexMCP, .indexPIP), (.indexPIP, .indexDIP), (.indexDIP, .indexTip),
        (.wrist, .middleMCP), (.middleMCP, .middlePIP), (.middlePIP, .middleDIP), (.middleDIP, .middleTip),
        (.wrist, .ringMCP), (.ringMCP, .ringPIP), (.ringPIP, .ringDIP), (.ringDIP, .ringTip),
        (.wrist, .littleMCP), (.littleMCP, .littlePIP), (.littlePIP, .littleDIP), (.littleDIP, .littleTip),
        (.indexMCP, .middleMCP), (.middleMCP, .ringMCP), (.ringMCP, .littleMCP),
    ]
}

/// A joint position in Vision's normalized image space: x 0→1 left→right and
/// y 0→1 bottom→top of the camera image, *not* mirrored.
nonisolated struct JointPoint: Equatable, Sendable {
    var x: Double
    var y: Double
    var confidence: Double

    func distance(to other: JointPoint) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// One camera frame's hand pose. `joints` contains whatever Vision returned,
/// including low-confidence points; the classifier decides what to trust.
nonisolated struct HandFrame: Equatable, Sendable {
    /// Seconds on a monotonic clock (the sample buffer's presentation time).
    let timestamp: TimeInterval
    let joints: [HandJoint: JointPoint]

    init(timestamp: TimeInterval, joints: [HandJoint: JointPoint]) {
        self.timestamp = timestamp
        self.joints = joints
    }
}
