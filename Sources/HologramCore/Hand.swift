import CoreGraphics

public enum Joint: Int, CaseIterable, Sendable {
    case wrist
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

public enum Finger: CaseIterable, Sendable {
    case index, middle, ring, little

    var mcp: Joint {
        switch self {
        case .index: .indexMCP
        case .middle: .middleMCP
        case .ring: .ringMCP
        case .little: .littleMCP
        }
    }

    var pip: Joint {
        switch self {
        case .index: .indexPIP
        case .middle: .middlePIP
        case .ring: .ringPIP
        case .little: .littlePIP
        }
    }

    var tip: Joint {
        switch self {
        case .index: .indexTip
        case .middle: .middleTip
        case .ring: .ringTip
        case .little: .littleTip
        }
    }
}

/// One tracked hand, as the user sees it in a mirror.
///
/// `x` grows to the user's right and `y` grows downward. Both axes are measured in frame heights,
/// so distances mean the same thing in every direction.
public struct Hand: Sendable {
    public let joints: [Joint: CGPoint]
    /// Midpoint of the index and middle knuckles. Unlike a fingertip, it barely moves during a pinch.
    public let anchor: CGPoint
    /// Roughly the wrist-to-knuckle length. Used to make every gesture independent of camera distance.
    public let size: CGFloat

    /// Returns nil when the joints that define the palm are missing.
    public init?(joints: [Joint: CGPoint]) {
        guard let wrist = joints[.wrist],
              let index = joints[.indexMCP],
              let middle = joints[.middleMCP]
        else { return nil }

        let length = wrist.distance(to: middle)
        // The palm looks short when the hand tips toward the camera, but its width stays the same.
        let width = joints[.littleMCP].map { index.distance(to: $0) * 1.4 } ?? 0
        let size = max(length, width)
        guard size > 0.02 else { return nil }

        self.joints = joints
        self.anchor = index.midpoint(to: middle)
        self.size = size
    }

    public subscript(joint: Joint) -> CGPoint? { joints[joint] }
}

public struct HandFrame: Sendable {
    public let time: Double
    public let hands: [Hand]
    /// Frame width divided by frame height.
    public let aspect: CGFloat

    public init(time: Double, hands: [Hand], aspect: CGFloat) {
        self.time = time
        self.hands = hands
        self.aspect = aspect
    }
}

extension CGPoint {
    public func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }

    public func midpoint(to other: CGPoint) -> CGPoint {
        CGPoint(x: (x + other.x) / 2, y: (y + other.y) / 2)
    }

    public static func + (a: CGPoint, b: CGVector) -> CGPoint { CGPoint(x: a.x + b.dx, y: a.y + b.dy) }
    public static func - (a: CGPoint, b: CGPoint) -> CGVector { CGVector(dx: a.x - b.x, dy: a.y - b.y) }
}

extension CGVector {
    public var length: CGFloat { hypot(dx, dy) }

    public static func * (v: CGVector, scale: CGFloat) -> CGVector {
        CGVector(dx: v.dx * scale, dy: v.dy * scale)
    }
}
