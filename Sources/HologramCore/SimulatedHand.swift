import CoreGraphics
import Foundation

/// The shape of a made-up hand: how far each finger curls and how closed the pinch is, from 0 to 1.
public struct HandShape: Sendable, Equatable {
    public var index: CGFloat
    public var middle: CGFloat
    public var ring: CGFloat
    public var little: CGFloat
    public var pinch: CGFloat

    public init(index: CGFloat, middle: CGFloat, ring: CGFloat, little: CGFloat, pinch: CGFloat = 0) {
        self.index = index
        self.middle = middle
        self.ring = ring
        self.little = little
        self.pinch = pinch
    }

    public static let palm = HandShape(index: 0, middle: 0, ring: 0, little: 0)
    public static let point = HandShape(index: 0, middle: 1, ring: 1, little: 1)
    public static let pinch = HandShape(index: 0.4, middle: 0.8, ring: 0.9, little: 0.9, pinch: 1)
    public static let twoFingers = HandShape(index: 0, middle: 0, ring: 1, little: 1)
    public static let threeFingers = HandShape(index: 0, middle: 0, ring: 0, little: 1)
    public static let horns = HandShape(index: 0, middle: 1, ring: 1, little: 0)
    public static let fist = HandShape(index: 1, middle: 1, ring: 1, little: 1)

    func blended(with other: HandShape, _ t: CGFloat) -> HandShape {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        return HandShape(
            index: mix(index, other.index),
            middle: mix(middle, other.middle),
            ring: mix(ring, other.ring),
            little: mix(little, other.little),
            pinch: mix(pinch, other.pinch)
        )
    }
}

extension Hand {
    /// Builds a hand from bone lengths, for the demo and tests. A right hand has its thumb on the left,
    /// as in a mirror.
    public static func simulated(_ shape: HandShape, at anchor: CGPoint, size: CGFloat, isRight: Bool = true) -> Hand {
        let fingers: [(joints: [Joint], knuckle: CGPoint, bones: [CGFloat], lean: CGFloat, curl: CGFloat)] = [
            ([.indexMCP, .indexPIP, .indexDIP, .indexTip], CGPoint(x: -0.28, y: -0.96), [0.44, 0.26, 0.21], -0.10, shape.index),
            ([.middleMCP, .middlePIP, .middleDIP, .middleTip], CGPoint(x: -0.04, y: -1.00), [0.49, 0.30, 0.22], -0.01, shape.middle),
            ([.ringMCP, .ringPIP, .ringDIP, .ringTip], CGPoint(x: 0.18, y: -0.95), [0.45, 0.28, 0.22], 0.08, shape.ring),
            ([.littleMCP, .littlePIP, .littleDIP, .littleTip], CGPoint(x: 0.38, y: -0.84), [0.35, 0.21, 0.19], 0.18, shape.little),
        ]
        let bend: [CGFloat] = [1.35, 1.75, 1.2]

        var local: [Joint: CGPoint] = [.wrist: .zero]
        for finger in fingers {
            var point = finger.knuckle
            var angle: CGFloat = 0
            local[finger.joints[0]] = point
            for (joint, (bone, bend)) in zip(finger.joints.dropFirst(), zip(finger.bones, bend)) {
                angle += bend * finger.curl
                point.x += bone * finger.lean
                point.y -= bone * cos(angle)
                local[joint] = point
            }
        }

        let openThumb: [(Joint, CGPoint)] = [
            (.thumbCMC, CGPoint(x: -0.26, y: -0.22)),
            (.thumbMP, CGPoint(x: -0.50, y: -0.48)),
            (.thumbIP, CGPoint(x: -0.68, y: -0.74)),
            (.thumbTip, CGPoint(x: -0.80, y: -0.98)),
        ]
        let target = local[.indexTip]! + CGVector(dx: -0.06, dy: 0.08)
        let reach = target - openThumb[3].1
        for (index, (joint, point)) in openThumb.enumerated() {
            local[joint] = point + reach * (shape.pinch * [0, 0.2, 0.6, 1][index])
        }

        let side: CGFloat = isRight ? 1 : -1
        let center = local[.indexMCP]!.midpoint(to: local[.middleMCP]!)
        let joints = local.mapValues {
            CGPoint(x: anchor.x + ($0.x - center.x) * size * side, y: anchor.y + ($0.y - center.y) * size)
        }
        return Hand(joints: joints)!
    }
}

/// A made-up hand that moves between shapes and places over time.
public struct HandScript: Sendable {
    public struct Step: Sendable {
        let start: Double
        let duration: Double
        let shape: HandShape
        let anchor: CGPoint
    }

    public private(set) var steps: [Step] = []
    public private(set) var duration = 0.0
    private let size: CGFloat
    private let isRight: Bool

    public init(at anchor: CGPoint, shape: HandShape, size: CGFloat = 0.2, isRight: Bool = true) {
        self.size = size
        self.isRight = isRight
        steps = [Step(start: 0, duration: 0, shape: shape, anchor: anchor)]
    }

    /// Changes shape, position, or both over `seconds`. Leaving both out holds still.
    public mutating func move(_ shape: HandShape? = nil, to anchor: CGPoint? = nil, over seconds: Double) {
        let last = steps.last!
        steps.append(Step(start: duration, duration: seconds, shape: shape ?? last.shape, anchor: anchor ?? last.anchor))
        duration += seconds
    }

    public mutating func shift(by offset: CGVector, over seconds: Double) {
        move(to: steps.last!.anchor + offset, over: seconds)
    }

    public func hand(at time: Double) -> Hand {
        var shape = steps[0].shape
        var anchor = steps[0].anchor
        for step in steps.dropFirst() where time >= step.start {
            let linear = step.duration > 0 ? min((time - step.start) / step.duration, 1) : 1
            let t = CGFloat(linear * linear * (3 - 2 * linear))
            shape = shape.blended(with: step.shape, t)
            anchor = anchor + (step.anchor - anchor) * t
        }
        return .simulated(shape, at: anchor, size: size, isRight: isRight)
    }
}
