import CoreGraphics
import Foundation

/// Smooths a jittery point: heavily when it is nearly still, lightly when it moves fast.
/// See Casiez et al., "1€ Filter" (CHI 2012).
struct OneEuroFilter: Sendable {
    var minimumCutoff: Double
    var speedCoefficient: Double

    private var value: CGPoint?
    private var velocity = CGVector.zero
    private var lastTime = 0.0

    init(minimumCutoff: Double, speedCoefficient: Double) {
        self.minimumCutoff = minimumCutoff
        self.speedCoefficient = speedCoefficient
    }

    mutating func reset() {
        value = nil
        velocity = .zero
    }

    mutating func filter(_ point: CGPoint, at time: Double) -> CGPoint {
        guard let previous = value, time > lastTime else {
            value = value ?? point
            lastTime = time
            return value!
        }
        let dt = time - lastTime
        lastTime = time

        let rawVelocity = (point - previous) * (1 / dt)
        let velocityBlend = Self.blend(cutoff: 1, dt: dt)
        velocity.dx += (rawVelocity.dx - velocity.dx) * velocityBlend
        velocity.dy += (rawVelocity.dy - velocity.dy) * velocityBlend

        let blend = Self.blend(cutoff: minimumCutoff + speedCoefficient * velocity.length, dt: dt)
        let next = previous + (point - previous) * blend
        value = next
        return next
    }

    private static func blend(cutoff: Double, dt: Double) -> Double {
        let tau = 1 / (2 * .pi * cutoff)
        return 1 / (1 + tau / dt)
    }
}
