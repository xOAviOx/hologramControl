import CoreGraphics

public enum Pose: Sendable, Equatable {
    /// A fist, a relaxed hand, or anything unrecognized.
    case none
    case point
    case pinch
    case twoFingers
    case threeFingers
    case palm
    /// Index and little fingers up, middle and ring fingers down.
    case horns
}

extension Hand {
    // These limits come from measuring about 1,000 photos of real hands (HaGRID sample). Straight
    // fingers mostly measured 1.29-1.49 and curled fingers below 1.1. Pinches mostly measured 0.05-0.20.
    private static let straightFinger: CGFloat = 1.15
    private static let pinchCloses: CGFloat = 0.25
    private static let pinchOpens: CGFloat = 0.40
    // In a fist the thumb also rests near the index fingertip, but that fingertip is tucked in
    // against its own knuckle. An OK sign can look the same, but its other fingers are straight.
    private static let tuckedFingertip: CGFloat = 0.35

    /// Gap between the thumb and index fingertips, in hand lengths.
    public var pinchGap: CGFloat? {
        guard let thumb = self[.thumbTip], let index = self[.indexTip] else { return nil }
        return thumb.distance(to: index) / size
    }

    public var pinchPoint: CGPoint? {
        guard let thumb = self[.thumbTip], let index = self[.indexTip] else { return nil }
        return thumb.midpoint(to: index)
    }

    public var isUpright: Bool {
        guard let wrist = self[.wrist], let middle = self[.middleMCP] else { return false }
        return wrist.y - middle.y > abs(wrist.x - middle.x)
    }

    func isStraight(_ finger: Finger) -> Bool {
        // Vision drops fingertips it can't see, which mostly happens when a finger is curled.
        guard let wrist = self[.wrist], let pip = self[finger.pip], let tip = self[finger.tip] else { return false }
        return tip.distance(to: wrist) > pip.distance(to: wrist) * Self.straightFinger
    }

    /// - Parameter pinching: whether the hand was pinching a moment ago. The fingers must open wider
    ///   to end a pinch than they closed to start it, so a drag doesn't flicker.
    public func pose(pinching: Bool = false) -> Pose {
        if let gap = pinchGap, let tip = self[.indexTip], let knuckle = self[.indexMCP] {
            let isFist = tip.distance(to: knuckle) / size < Self.tuckedFingertip
                && !(isStraight(.middle) && isStraight(.ring))
            if gap < (pinching ? Self.pinchOpens : Self.pinchCloses), pinching || !isFist { return .pinch }
        }

        switch (isStraight(.index), isStraight(.middle), isStraight(.ring), isStraight(.little)) {
        case (true, false, false, false): return .point
        case (true, true, false, false): return .twoFingers
        case (true, true, true, false): return .threeFingers
        case (true, true, true, true): return .palm
        case (true, false, false, true): return .horns
        default: return .none
        }
    }
}
