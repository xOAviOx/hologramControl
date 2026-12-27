import CoreGraphics

/// Follows one hand across frames: its steady pose, position history, and speed.
struct HandTrack: Sendable {
    private(set) var hand: Hand
    private(set) var lastSeen: Double
    /// The pose after ignoring brief misreadings.
    private(set) var pose: Pose = .none
    private(set) var poseSince: Double
    /// Smoothed hand size, so distances measured in hand lengths don't jitter.
    private(set) var size: CGFloat

    private var candidate: Pose = .none
    private var candidateSince: Double
    private var history: [(time: Double, anchor: CGPoint)]

    init(hand: Hand, time: Double) {
        self.hand = hand
        self.size = hand.size
        self.lastSeen = time
        self.poseSince = time
        self.candidateSince = time
        self.history = [(time, hand.anchor)]
        self.candidate = hand.pose()
    }

    mutating func update(with hand: Hand, at time: Double) {
        self.hand = hand
        lastSeen = time
        size += (hand.size - size) * 0.2
        history.append((time, hand.anchor))
        history.removeAll { time - $0.time > 0.6 }

        let reading = hand.pose(pinching: pose == .pinch)
        if reading != candidate {
            candidate = reading
            candidateSince = time
        }
        guard candidate != pose, time - candidateSince >= confirmationTime(for: candidate) else { return }
        // Motion blur garbles the fingers in the middle of a swipe, so keep the palm until it slows.
        if pose == .palm, velocity().length > 3 { return }
        pose = candidate
        poseSince = time
    }

    private func confirmationTime(for next: Pose) -> Double {
        if next == .pinch { return 0.03 }
        if pose == .pinch { return 0.06 }
        return 0.1
    }

    /// Movement over the last `window` seconds, in hand lengths, ignoring anything before `start`.
    func displacement(over window: Double, since start: Double = -.infinity) -> CGVector {
        guard let first = history.first(where: { lastSeen - $0.time <= window + 0.001 && $0.time >= start }) else {
            return .zero
        }
        return (hand.anchor - first.anchor) * (1 / size)
    }

    /// Hand lengths per second.
    func velocity() -> CGVector {
        guard let first = history.first(where: { lastSeen - $0.time <= 0.101 }), lastSeen > first.time else {
            return .zero
        }
        return (hand.anchor - first.anchor) * (1 / (size * (lastSeen - first.time)))
    }
}
