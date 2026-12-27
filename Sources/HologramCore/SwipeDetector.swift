import CoreGraphics

/// Spots quick sideways or upward hand movements.
struct SwipeDetector: Sendable {
    private var start: Double?
    private var last: (time: Double, direction: SwipeDirection)?

    private static let distance: CGFloat = 1.2
    private static let window = 0.25
    private static let returnTime = 0.9
    static let stillSpeed: CGFloat = 1.5

    /// Call when the hand stops making the swiping pose.
    mutating func interrupt() { start = nil }

    mutating func update(_ track: HandTrack, at now: Double) -> SwipeDirection? {
        // Every swipe starts from a hand that has settled. Otherwise raising a hand, or bringing it
        // back after a swipe, would count as another one.
        guard let start else {
            if now - track.poseSince >= 0.1, track.velocity().length < Self.stillSpeed { self.start = now }
            return nil
        }
        let moved = track.displacement(over: Self.window, since: start)
        let direction: SwipeDirection
        if abs(moved.dx) > Self.distance, abs(moved.dx) > abs(moved.dy) * 1.8 {
            direction = moved.dx < 0 ? .left : .right
        } else if moved.dy < -Self.distance, abs(moved.dy) > abs(moved.dx) * 1.8 {
            direction = .up
        } else {
            return nil
        }
        self.start = nil
        if let last, now - last.time < Self.returnTime, last.direction != direction { return nil }
        last = (now, direction)
        return direction
    }
}
