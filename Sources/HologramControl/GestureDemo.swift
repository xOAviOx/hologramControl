import CoreGraphics
import HologramCore

/// A simulated performance of every gesture. It feeds the real engine, so the overlay behaves exactly as
/// it does with the camera.
struct GestureDemo {
    static let aspect: CGFloat = 16.0 / 9

    private(set) var time = 0.0
    private var captions: [(start: Double, text: String)] = []
    private var first: HandScript
    private var second: HandScript
    private var secondVisible: [ClosedRange<Double>] = []

    private static let center = CGPoint(x: 0.95, y: 0.5)
    private static let side = CGPoint(x: 0.55, y: 0.52)

    var isFinished: Bool { time > first.duration }
    var caption: String? { captions.last { $0.start <= time }?.text }

    init() {
        first = HandScript(at: Self.center, shape: .palm)
        second = HandScript(at: Self.side, shape: .palm, isRight: false)

        scene("Hold up an open palm to wake it") { $0.move(over: 1.5) }
        scene("Point to move the cursor") {
            $0.move(.point, over: 0.25)
            $0.move(to: CGPoint(x: 1.1, y: 0.42), over: 0.8)
            $0.move(to: CGPoint(x: 0.85, y: 0.55), over: 0.9)
            $0.move(over: 0.2)
        }
        scene("Pinch to click") {
            $0.move(over: 0.4)
            $0.move(.pinch, over: 0.18)
            $0.move(over: 0.12)
            $0.move(.point, over: 0.18)
            $0.move(over: 0.6)
        }
        scene("Pinch and move to drag") {
            $0.move(.pinch, over: 0.2)
            $0.move(to: CGPoint(x: 1.08, y: 0.46), over: 1)
            $0.move(over: 0.2)
            $0.move(.point, over: 0.2)
            $0.move(over: 0.4)
        }
        scene("Two fingers scroll") {
            $0.move(.twoFingers, to: Self.center, over: 0.4)
            $0.move(over: 0.2)
            $0.shift(by: CGVector(dx: 0, dy: -0.12), over: 0.5)
            $0.shift(by: CGVector(dx: 0, dy: 0.12), over: 0.5)
        }
        scene("Three fingers carry a window. Push it to an edge to snap") {
            $0.move(.point, over: 0.3)
            $0.move(.threeFingers, over: 0.2)
            $0.move(over: 0.4)
            $0.move(to: CGPoint(x: 0.56, y: 0.5), over: 1)
            $0.move(over: 0.6)
            $0.move(.palm, over: 0.2)
            $0.move(over: 0.4)
        }
        scene("Swipe an open palm to switch apps") {
            $0.move(to: CGPoint(x: 1.05, y: 0.5), over: 0.7)
            $0.move(over: 0.4)
            $0.shift(by: CGVector(dx: -0.4, dy: 0), over: 0.22)
            $0.move(over: 0.9)
        }
        scene("Swipe up for Mission Control") {
            $0.move(to: CGPoint(x: 0.95, y: 0.62), over: 0.7)
            $0.move(over: 0.4)
            $0.shift(by: CGVector(dx: 0, dy: -0.32), over: 0.2)
            $0.move(over: 0.9)
        }
        scene("Index and little fingers: raise or lower for volume") {
            $0.move(.horns, to: CGPoint(x: 0.95, y: 0.55), over: 0.5)
            $0.move(over: 0.3)
            $0.shift(by: CGVector(dx: 0, dy: -0.22), over: 0.9)
            $0.shift(by: CGVector(dx: 0, dy: 0.10), over: 0.6)
            $0.move(.palm, over: 0.25)
            $0.move(over: 0.2)
        }

        let bothStart = first.duration
        second.move(over: bothStart)
        scene("Pinch with both hands and pull apart to resize") {
            $0.move(.point, to: CGPoint(x: 1.06, y: 0.52), over: 0.4)
            $0.move(.pinch, over: 0.2)
            $0.move(over: 0.4)
            $0.shift(by: CGVector(dx: 0.16, dy: 0), over: 0.9)
            $0.shift(by: CGVector(dx: -0.10, dy: 0), over: 0.6)
            $0.move(.palm, over: 0.25)
            $0.move(over: 0.4)
        }
        second.move(.point, to: CGPoint(x: 0.72, y: 0.52), over: 0.4)
        second.move(.pinch, over: 0.2)
        second.move(over: 0.4)
        second.shift(by: CGVector(dx: -0.16, dy: 0), over: 0.9)
        second.shift(by: CGVector(dx: 0.10, dy: 0), over: 0.6)
        second.move(.palm, over: 0.25)
        second.move(over: 0.4)

        scene("Swipe both palms to switch desktops") {
            $0.move(to: CGPoint(x: 1.2, y: 0.5), over: 0.5)
            $0.move(over: 0.4)
            $0.shift(by: CGVector(dx: -0.38, dy: 0), over: 0.22)
            $0.move(over: 0.9)
        }
        second.move(to: CGPoint(x: 0.75, y: 0.5), over: 0.5)
        second.move(over: 0.4)
        second.shift(by: CGVector(dx: -0.38, dy: 0), over: 0.22)
        second.move(over: 0.9)
        secondVisible = [bothStart...first.duration]
    }

    private mutating func scene(_ caption: String, _ build: (inout HandScript) -> Void) {
        captions.append((first.duration, caption))
        build(&first)
    }

    mutating func advance(by dt: Double) -> HandFrame {
        time += dt
        var hands = [first.hand(at: time)]
        if secondVisible.contains(where: { $0.contains(time) }) { hands.append(second.hand(at: time)) }
        return HandFrame(time: time, hands: hands, aspect: Self.aspect)
    }
}
