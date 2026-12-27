import CoreGraphics
import Testing
@testable import HologramCore

struct PoseTests {
    @Test(arguments: [
        (HandShape.palm, Pose.palm),
        (.point, .point),
        (.pinch, .pinch),
        (.twoFingers, .twoFingers),
        (.threeFingers, .threeFingers),
        (.horns, .horns),
        (.fist, .none),
    ])
    func recognizesEveryPoseAtAnyDistanceAndOnEitherHand(shape: HandShape, expected: Pose) {
        for size in [0.06, 0.12, 0.2, 0.35] {
            for isRight in [true, false] {
                let hand = Hand.simulated(shape, at: CGPoint(x: 0.9, y: 0.5), size: size, isRight: isRight)
                #expect(hand.pose() == expected)
            }
        }
    }

    @Test func pinchMustOpenWiderThanItClosed() {
        var halfway = HandShape.pinch
        halfway.pinch = 0.65
        let hand = Hand.simulated(halfway, at: CGPoint(x: 0.9, y: 0.5), size: 0.2)
        #expect(hand.pose(pinching: false) != .pinch)
        #expect(hand.pose(pinching: true) == .pinch)
    }

    @Test func okSignIsAPinchEvenWithTheIndexFingerFoldedTight() {
        let okSign = HandShape(index: 0.75, middle: 0, ring: 0, little: 0, pinch: 1)
        #expect(Hand.simulated(okSign, at: CGPoint(x: 0.9, y: 0.5), size: 0.2).pose() == .pinch)
    }

    @Test func handWithoutPalmJointsIsIgnored() {
        #expect(Hand(joints: [.indexTip: .zero, .wrist: CGPoint(x: 0, y: 1)]) == nil)
    }
}
