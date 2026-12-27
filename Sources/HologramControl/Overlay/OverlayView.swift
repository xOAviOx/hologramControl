import AppKit
import HologramCore

/// Everything the overlay needs to draw one frame. Positions are in points from the top left.
struct OverlayScene {
    var mode = GestureMode.standby
    var cursor = CGPoint.zero
    var primary: Hand?
    var primaryPlace = CGPoint.zero
    var secondary: Hand?
    var secondaryPlace = CGPoint.zero
    var activation = 0.0
    var window: CGRect?
    var snap: CGRect?
}

@MainActor
final class OverlayView: NSView {
    private let scale: CGFloat
    private let frameMarks = GlowLine(width: 1.5)
    private let snapPreview = CAShapeLayer()
    private let windowMarks = GlowLine(width: 2)
    private let primaryHand = HandGlyph()
    private let secondaryHand = HandGlyph()
    private let reticle = CALayer()
    private let innerRing = GlowLine(width: 2)
    private let outerRing = CALayer()
    private let outerArcs = GlowLine(width: 1.5)
    private let pinchRing = GlowLine(width: 2.5, color: Palette.amber)
    private let activationRing = GlowLine(width: 4)
    private let modeLabel: HUDLabel
    private let toast: HUDLabel
    private let caption: HUDLabel
    private let dial = CALayer()
    private let dialTrack = GlowLine(width: 2)
    private let dialValue = GlowLine(width: 5)
    private let dialLabel: HUDLabel
    private let appStrip = CALayer()
    private let effects = CALayer()

    private var ringScale: CGFloat = 1
    private var dialShownAt = -Double.infinity
    private var lastActivity = 0.0
    private var clock = 0.0

    /// Puts the origin at the top left, matching the camera and `CGEvent`. AppKit applies it to the layers.
    override var isFlipped: Bool { true }

    /// False once everything has faded out, so the display link can pause.
    var isBusy: Bool { clock - lastActivity < 2.5 }

    init(frame: CGRect, scale: CGFloat) {
        self.scale = scale
        modeLabel = HUDLabel(size: 11, padding: CGSize(width: 8, height: 3), scale: scale)
        toast = HUDLabel(size: 17, padding: CGSize(width: 20, height: 10), scale: scale)
        caption = HUDLabel(size: 20, padding: CGSize(width: 24, height: 12), scale: scale)
        dialLabel = HUDLabel(size: 15, padding: CGSize(width: 10, height: 4), scale: scale)
        super.init(frame: frame)

        let root = CALayer()
        layer = root
        wantsLayer = true
        buildLayers(in: root)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    // MARK: - Setup

    private func buildLayers(in root: CALayer) {
        frameMarks.path = .corners(of: bounds.insetBy(dx: 14, dy: 14), length: 46)
        frameMarks.layer.opacity = 0

        snapPreview.fillColor = Palette.cyan.copy(alpha: 0.14)
        snapPreview.strokeColor = Palette.cyan
        snapPreview.lineWidth = 2
        snapPreview.lineDashPattern = [14, 8]
        snapPreview.opacity = 0

        innerRing.path = .arc(radius: 15)
        let arcs = CGMutablePath()
        for index in 0..<3 {
            let start = CGFloat(index) * 2 * .pi / 3
            arcs.move(to: CGPoint(x: 26 * cos(start), y: 26 * sin(start)))
            arcs.addArc(center: .zero, radius: 26, startAngle: start, endAngle: start + 1.4, clockwise: false)
        }
        outerArcs.path = arcs
        outerRing.addSublayer(outerArcs.layer)
        pinchRing.path = .arc(radius: 20, from: -.pi / 2)
        pinchRing.end = 0
        [outerRing, innerRing.layer, pinchRing.layer].forEach(reticle.addSublayer)
        reticle.opacity = 0
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.byValue = 2 * Double.pi
            spin.duration = 9
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            outerRing.add(spin, forKey: "spin")
        }

        activationRing.path = .arc(radius: 86, from: -.pi / 2)
        activationRing.end = 0

        dialTrack.path = .arc(radius: 74, from: .pi * 0.75, sweep: .pi * 1.5)
        dialTrack.layer.opacity = 0.45
        dialValue.path = dialTrack.path
        dialLabel.layer.position = CGPoint(x: 0, y: 74)
        [dialTrack.layer, dialValue.layer, dialLabel.layer].forEach(dial.addSublayer)
        dial.opacity = 0

        toast.layer.opacity = 0
        toast.layer.position = CGPoint(x: bounds.midX, y: bounds.height - 130)
        caption.layer.opacity = 0
        caption.layer.position = CGPoint(x: bounds.midX, y: 110)
        modeLabel.layer.opacity = 0
        appStrip.opacity = 0

        [
            frameMarks.layer, snapPreview, windowMarks.layer, effects, secondaryHand.layer, primaryHand.layer,
            activationRing.layer, dial, reticle, modeLabel.layer, appStrip, toast.layer, caption.layer,
        ].forEach(root.addSublayer)
    }

    // MARK: - Drawing

    func draw(_ scene: OverlayScene, dt: Double) {
        clock += dt
        if scene.mode != .standby || scene.activation > 0 { lastActivity = clock }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let isActive = scene.mode != .standby
        fade(frameMarks.layer, toward: isActive ? 0.8 : 0, dt)
        drawHands(scene, dt)
        drawReticle(scene, dt)
        drawWindow(scene, dt)

        activationRing.layer.position = primaryHand.knuckles
        activationRing.end = scene.activation
        activationRing.layer.opacity = scene.activation > 0 ? 1 : 0

        dial.position = primaryHand.knuckles
        fade(dial, toward: scene.mode == .media && clock - dialShownAt < 1.2 ? 1 : 0, dt)
    }

    private func drawHands(_ scene: OverlayScene, _ dt: Double) {
        let isVisible = scene.mode != .standby || scene.activation > 0
        let color = scene.mode == .pressing || scene.mode == .resizing ? Palette.amber : Palette.cyan
        let grip: HandGlyph.Grip
        let place: CGPoint
        switch scene.mode {
        case .pointing: (grip, place) = (.fingertip, scene.cursor)
        case .pressing: (grip, place) = (.pinch, scene.cursor)
        case .movingWindow: (grip, place) = (.knuckles, scene.cursor)
        default: (grip, place) = (.knuckles, scene.primaryPlace)
        }
        primaryHand.update(isVisible ? scene.primary : nil, grip: grip, at: place, color: color, dt: dt)
        secondaryHand.update(
            scene.mode != .standby ? scene.secondary : nil, grip: .knuckles, at: scene.secondaryPlace,
            color: scene.mode == .resizing ? Palette.amber : Palette.cyan, dt: dt
        )
    }

    private func drawReticle(_ scene: OverlayScene, _ dt: Double) {
        let isAiming = [.pointing, .pressing, .movingWindow, .scrolling].contains(scene.mode)
        fade(reticle, toward: isAiming ? 1 : 0, dt)
        reticle.position = scene.cursor

        let closed = scene.mode == .pressing ? 1 : max(0, min(1, (0.8 - (scene.primary?.pinchGap ?? 1)) / 0.55))
        pinchRing.end = scene.mode == .pointing || scene.mode == .pressing ? closed : 0
        ringScale += ((scene.mode == .pressing ? 0.72 : 1) - ringScale) * (1 - exp(-dt / 0.05))
        reticle.transform = CATransform3DMakeScale(ringScale, ringScale, 1)
        innerRing.color = scene.mode == .pressing ? Palette.amber : Palette.cyan

        let text: String? = switch scene.mode {
        case .scrolling: "SCROLL"
        case .movingWindow: scene.snap == nil ? "MOVE WINDOW" : "LET GO TO SNAP"
        case .resizing: "RESIZE"
        default: nil
        }
        if let text { modeLabel.set(text) }
        fade(modeLabel.layer, toward: text == nil ? 0 : 1, dt)
        let place = scene.mode == .resizing ? scene.window.map { CGPoint(x: $0.midX, y: $0.midY) } ?? scene.cursor : scene.cursor
        let half = modeLabel.layer.bounds.width / 2 + 24
        modeLabel.layer.position = CGPoint(
            x: min(max(place.x, half), bounds.width - half),
            y: place.y + 48 > bounds.height - 24 ? place.y - 48 : place.y + 48
        )
    }

    private func drawWindow(_ scene: OverlayScene, _ dt: Double) {
        if let window = scene.window {
            windowMarks.path = .corners(of: window.insetBy(dx: -6, dy: -6), length: min(window.width, window.height, 240) / 5)
        }
        fade(windowMarks.layer, toward: scene.window == nil ? 0 : 1, dt)
        if let snap = scene.snap {
            snapPreview.path = CGPath(roundedRect: snap.insetBy(dx: 6, dy: 6), cornerWidth: 14, cornerHeight: 14, transform: nil)
        }
        fade(snapPreview, toward: scene.snap == nil ? 0 : 1, dt)
    }

    private func fade(_ layer: CALayer, toward goal: Float, _ dt: Double) {
        layer.opacity += (goal - layer.opacity) * Float(1 - exp(-dt / 0.06))
        if abs(layer.opacity - goal) < 0.01 { layer.opacity = goal }
    }

    // MARK: - Effects

    func showToast(_ text: String, for seconds: Double = 1.4) {
        lastActivity = max(lastActivity, clock + seconds - 1.4)
        withoutAnimation { toast.set(text) }
        flash(toast.layer, for: seconds)
    }

    /// Stays up until it is replaced or set to nil.
    func setCaption(_ text: String?) {
        withoutAnimation {
            if let text { caption.set(text) }
            caption.layer.opacity = text == nil ? 0 : 1
        }
    }

    func showVolume(_ level: Double) {
        dialShownAt = clock
        withoutAnimation {
            dialValue.end = level
            dialLabel.set("\(Int((level * 100).rounded()))%")
        }
    }

    func showApps(_ icons: [NSImage], selected: Int) {
        lastActivity = clock
        withoutAnimation {
            appStrip.sublayers?.forEach { $0.removeFromSuperlayer() }
            // Keep the selected app in view when there are too many to fit.
            let limit = max(Int((bounds.width - 120) / 84), 1)
            let first = max(0, min(selected - limit / 2, icons.count - limit))
            let shown = Array(icons.dropFirst(first).prefix(limit))
            let size: CGFloat = 60, gap: CGFloat = 24
            appStrip.bounds = CGRect(x: 0, y: 0, width: CGFloat(shown.count) * (size + gap) + gap, height: size + gap * 2)
            appStrip.position = CGPoint(x: bounds.midX, y: bounds.midY)
            appStrip.backgroundColor = Palette.panel
            appStrip.borderColor = Palette.cyan.copy(alpha: 0.5)
            appStrip.borderWidth = 1
            appStrip.cornerRadius = 22
            for (index, icon) in shown.enumerated() {
                let frame = CGRect(x: gap + CGFloat(index) * (size + gap), y: gap, width: size, height: size)
                let layer = CALayer()
                layer.frame = frame
                layer.contents = icon.layerContents(forContentsScale: scale)
                layer.contentsGravity = .resizeAspect
                layer.contentsScale = scale
                layer.opacity = index + first == selected ? 1 : 0.55
                appStrip.addSublayer(layer)
                if index + first == selected {
                    let marks = GlowLine(width: 2)
                    marks.path = .corners(of: frame.insetBy(dx: -8, dy: -8), length: 16)
                    appStrip.addSublayer(marks.layer)
                }
            }
        }
        flash(appStrip, for: 1.1)
    }

    func ripple(at point: CGPoint) {
        let ring = CAShapeLayer()
        ring.path = .arc(radius: 16)
        ring.fillColor = nil
        ring.strokeColor = Palette.amber
        ring.lineWidth = 3
        ring.position = point
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.6
        grow.toValue = 3.2
        let vanish = CABasicAnimation(keyPath: "opacity")
        vanish.fromValue = 1
        vanish.toValue = 0
        run([grow, vanish], on: ring, for: 0.45)
    }

    func sweep(_ direction: SwipeDirection) {
        let angle: CGFloat = switch direction {
        case .right: 0
        case .left: .pi
        case .up: -.pi / 2
        }
        let origin = primaryHand.knuckles
        for index in 0..<4 {
            let chevron = GlowLine(width: 4)
            let path = CGMutablePath()
            path.addLines(between: [CGPoint(x: -16, y: -38), CGPoint(x: 12, y: 0), CGPoint(x: -16, y: 38)])
            chevron.path = path
            chevron.layer.position = origin
            chevron.layer.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            let distance = 90 + CGFloat(index) * 60
            let travel = CABasicAnimation(keyPath: "position")
            travel.fromValue = origin + CGVector(dx: cos(angle) * distance * 0.5, dy: sin(angle) * distance * 0.5)
            travel.toValue = origin + CGVector(dx: cos(angle) * distance * 1.7, dy: sin(angle) * distance * 1.7)
            travel.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let vanish = CAKeyframeAnimation(keyPath: "opacity")
            vanish.values = [0, 1 - Double(index) * 0.18, 0]
            run([travel, vanish], on: chevron.layer, for: 0.6)
        }
    }

    private func run(_ animations: [CAAnimation], on layer: CALayer, for seconds: Double) {
        layer.opacity = 0
        effects.addSublayer(layer)
        CATransaction.begin()
        CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = seconds
        layer.add(group, forKey: nil)
        CATransaction.commit()
    }

    private func flash(_ layer: CALayer, for seconds: Double) {
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [layer.presentation()?.opacity ?? 0, 1, 1, 0]
        animation.keyTimes = [0, NSNumber(value: 0.12 / seconds), NSNumber(value: 1 - 0.3 / seconds), 1]
        animation.duration = seconds
        layer.add(animation, forKey: "flash")
    }

    private func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}
