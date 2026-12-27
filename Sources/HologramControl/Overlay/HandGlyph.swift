import AppKit
import HologramCore

/// The glowing hand. It is drawn at a fixed size, so it looks the same however far away the user sits.
@MainActor
final class HandGlyph {
    /// The part of the hand that sits exactly on `target`.
    enum Grip: Equatable { case fingertip, pinch, knuckles }

    let layer = CALayer()
    private(set) var knuckles = CGPoint.zero

    private let lines = GlowLine(width: 2)
    private let joints = CAShapeLayer()
    private let handLength: CGFloat = 92
    private var shape: [Joint: CGVector] = [:]
    private var grip = Grip.knuckles
    /// Left over from switching grip or target. It fades out so the hand glides instead of jumping.
    private var slip = CGVector.zero

    private static let bones: [[Joint]] = [
        [.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip],
        [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
        [.middleMCP, .middlePIP, .middleDIP, .middleTip],
        [.ringMCP, .ringPIP, .ringDIP, .ringTip],
        [.wrist, .littleMCP, .littlePIP, .littleDIP, .littleTip],
        [.indexMCP, .middleMCP, .ringMCP, .littleMCP],
    ]
    private static let fingertips: Set<Joint> = [.thumbTip, .indexTip, .middleTip, .ringTip, .littleTip]

    init() {
        joints.fillColor = Palette.white
        layer.addSublayer(lines.layer)
        layer.addSublayer(joints)
        layer.opacity = 0
    }

    func update(_ hand: Hand?, grip nextGrip: Grip, at target: CGPoint, color: CGColor, dt: Double) {
        guard let hand else {
            layer.opacity = max(layer.opacity - Float(dt / 0.2), 0)
            if layer.opacity == 0 { shape = [:] }
            return
        }
        let isNew = shape.isEmpty
        let blend = isNew ? 1 : 1 - exp(-dt / 0.035)
        let scale = handLength / hand.size
        var next: [Joint: CGVector] = [:]
        for (joint, point) in hand.joints {
            let goal = (point - hand.anchor) * scale
            let previous = shape[joint] ?? goal
            next[joint] = CGVector(dx: previous.dx + (goal.dx - previous.dx) * blend, dy: previous.dy + (goal.dy - previous.dy) * blend)
        }
        shape = next

        var base = target + offset(for: nextGrip) * -1
        if isNew {
            slip = .zero
        } else {
            if grip != nextGrip || (knuckles - base).length > 160 { slip = knuckles - base }
            slip = slip * exp(-dt / 0.07)
        }
        grip = nextGrip
        base = base + slip
        knuckles = base

        layer.opacity = min(layer.opacity + Float(dt / 0.15), 1)
        lines.color = color
        draw(at: base)
    }

    private func offset(for grip: Grip) -> CGVector {
        switch grip {
        case .fingertip: return shape[.indexTip] ?? .zero
        case .pinch:
            guard let thumb = shape[.thumbTip], let index = shape[.indexTip] else { return .zero }
            return CGVector(dx: (thumb.dx + index.dx) / 2, dy: (thumb.dy + index.dy) / 2)
        case .knuckles: return .zero
        }
    }

    private func draw(at base: CGPoint) {
        let bones = CGMutablePath()
        for chain in Self.bones {
            let points = chain.compactMap { shape[$0] }.map { base + $0 }
            guard points.count > 1 else { continue }
            bones.addLines(between: points)
        }
        lines.path = bones

        let dots = CGMutablePath()
        for (joint, vector) in shape {
            let radius: CGFloat = Self.fingertips.contains(joint) ? 4 : 2.5
            let center = base + vector
            dots.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        joints.path = dots
    }
}
