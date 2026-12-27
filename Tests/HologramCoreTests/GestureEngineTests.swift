import CoreGraphics
import Testing
@testable import HologramCore

private let center = CGPoint(x: 0.9, y: 0.5)
private let handSize: CGFloat = 0.2

/// Plays simulated hands into an engine at camera speed, with camera-like jitter.
private struct Player {
    var engine = GestureEngine()
    var events: [GestureEvent] = []
    var time = 0.0
    var jitter: CGFloat = 0.002
    private var random = SystemRandomNumberGenerator()

    /// Starts with the engine awake and the hand at `center`.
    static func awake() -> Player {
        var player = Player()
        player.play(HandScript(at: center, shape: .palm, size: handSize), for: 1)
        #expect(player.engine.mode == .ready)
        player.events = []
        return player
    }

    mutating func play(_ scripts: HandScript..., for seconds: Double? = nil, dropping isDropped: (Double) -> Bool = { _ in false }) {
        let length = seconds ?? scripts.map(\.duration).max()!
        var elapsed = 0.0
        while elapsed < length {
            let hands = isDropped(elapsed) ? [] : scripts.map { shake($0.hand(at: elapsed)) }
            events += engine.update(HandFrame(time: time, hands: hands, aspect: 16.0 / 9))
            time += 1.0 / 30
            elapsed += 1.0 / 30
        }
    }

    mutating func playNothing(for seconds: Double) {
        let end = time + seconds
        while time < end {
            events += engine.update(HandFrame(time: time, hands: [], aspect: 16.0 / 9))
            time += 1.0 / 30
        }
    }

    private mutating func shake(_ hand: Hand) -> Hand {
        Hand(joints: hand.joints.mapValues {
            CGPoint(
                x: $0.x + .random(in: -jitter...jitter, using: &random),
                y: $0.y + .random(in: -jitter...jitter, using: &random)
            )
        })!
    }

    /// Everything except cursor movement.
    var actions: [GestureEvent] {
        events.filter { if case .cursorMoved = $0 { false } else { true } }
    }
}

private func script(_ shape: HandShape, _ build: (inout HandScript) -> Void = { _ in }) -> HandScript {
    var script = HandScript(at: center, shape: shape, size: handSize)
    build(&script)
    return script
}

private func isPress(_ event: GestureEvent) -> Bool { if case .pressBegan = event { true } else { false } }
private func isRelease(_ event: GestureEvent) -> Bool { if case .pressEnded = event { true } else { false } }

struct ActivationTests {
    @Test func stillPalmWakesTheEngineAndCentersTheCursor() {
        var player = Player()
        player.play(script(.palm), for: 1)
        #expect(player.actions == [.activated])
        #expect(player.engine.cursor.distance(to: CGPoint(x: 0.5, y: 0.5)) < 0.05)
    }

    @Test(arguments: [HandShape.point, .pinch, .twoFingers, .threeFingers, .horns, .fist])
    func otherPosesDoNothingInStandby(shape: HandShape) {
        var player = Player()
        player.play(script(shape), for: 3)
        #expect(player.events.isEmpty)
    }

    @Test func brieflyShownOrWavingPalmDoesNotWakeIt() {
        var player = Player()
        player.play(script(.fist) { $0.move(.palm, over: 0.1); $0.move(over: 0.3); $0.move(.fist, over: 0.1); $0.move(over: 1) })
        player.play(script(.palm) { for i in 0..<10 { $0.shift(by: CGVector(dx: i % 2 == 0 ? 0.3 : -0.3, dy: 0), over: 0.25) } })
        #expect(player.events.isEmpty)
    }

    @Test func sleepsAfterTheHandLeavesOrRests() {
        var player = Player.awake()
        player.playNothing(for: 1.5)
        #expect(player.actions.isEmpty)
        player.playNothing(for: 1)
        #expect(player.actions == [.deactivated])

        player = .awake()
        player.play(script(.fist), for: 3.5)
        #expect(player.actions == [.deactivated])
    }

    @Test func anotherHandInViewDoesNotBlockThePalm() {
        var player = Player()
        let resting = HandScript(at: CGPoint(x: 0.3, y: 0.7), shape: .fist, size: 0.3, isRight: false)
        player.play(resting, for: 0.5)
        player.play(resting, script(.palm), for: 1)
        #expect(player.actions == [.activated])
    }
}

struct CursorTests {
    @Test func reachesEveryCornerOfTheScreen() {
        for (dx, dy, corner) in [(-0.36, -0.23, CGPoint(x: 0, y: 0)), (0.36, 0.23, CGPoint(x: 1, y: 1))] {
            var player = Player.awake()
            player.play(script(.palm) { $0.move(.point, over: 0.2); $0.shift(by: CGVector(dx: dx, dy: dy), over: 0.6); $0.move(over: 0.6) })
            #expect(player.engine.cursor.distance(to: corner) < 0.02)
        }
    }

    @Test func staysSteadyWhilePointingAtOneSpot() {
        var player = Player.awake()
        player.play(script(.point), for: 1.5)
        var seen: [CGPoint] = []
        for _ in 0..<60 {
            player.play(script(.point), for: 1.0 / 30)
            seen.append(player.engine.cursor)
        }
        let spread = seen.map(\.x).max()! - seen.map(\.x).min()!
        // Under 6 points on a 1470-point-wide MacBook Air screen.
        #expect(spread < 0.004)
    }
}

struct PinchTests {
    @Test func quickPinchClicksOnceWithoutMovingTheCursor() throws {
        var player = Player.awake()
        player.play(script(.point), for: 0.6)
        let aim = player.engine.cursor
        player.events = []
        player.play(script(.point) { $0.move(.pinch, over: 0.12); $0.move(over: 0.1); $0.move(.point, over: 0.12); $0.move(over: 0.4) })
        try #require(player.actions.count == 2)
        guard case .pressBegan(let down) = player.actions[0], case .pressEnded(let up) = player.actions[1] else {
            Issue.record("Expected a click, got \(player.actions)")
            return
        }
        #expect(down == up)
        #expect(down.distance(to: aim) < 0.01)
    }

    @Test func pinchAndMoveDragsWithoutLettingGo() throws {
        var player = Player.awake()
        player.play(script(.point), for: 0.5)
        player.events = []
        player.play(script(.point) {
            $0.move(.pinch, over: 0.15)
            $0.shift(by: CGVector(dx: 0.2, dy: 0), over: 0.8)
            $0.move(over: 0.3)
            $0.move(.point, over: 0.15)
            $0.move(over: 0.3)
        })
        try #require(player.actions.count == 2)
        guard case .pressBegan(let down) = player.actions[0], case .pressEnded(let up) = player.actions[1] else {
            Issue.record("Expected a drag, got \(player.actions)")
            return
        }
        #expect(up.x - down.x > 0.2)
        #expect(abs(up.y - down.y) < 0.02)
    }

    @Test func dragSurvivesDroppedFramesButEndsWhenTheHandIsGone() {
        var player = Player.awake()
        player.play(script(.point), for: 0.3)
        player.events = []
        player.play(script(.pinch), for: 1) { $0 > 0.5 && $0 < 0.68 }
        #expect(player.actions.filter(isPress).count == 1)
        #expect(player.actions.filter(isRelease).isEmpty)
        player.playNothing(for: 0.5)
        #expect(player.actions.filter(isRelease).count == 1)
    }

    @Test func turningOffMidDragReleasesTheButton() {
        var player = Player.awake()
        player.play(script(.pinch), for: 0.5)
        #expect(player.engine.mode == .pressing)
        let events = player.engine.deactivate()
        #expect(events.contains(where: isRelease))
        #expect(events.last == .deactivated)
    }

    @Test func makingAFistDoesNotClick() {
        var player = Player.awake()
        player.play(script(.point), for: 0.4)
        player.events = []
        player.play(script(.point) { $0.move(.fist, over: 0.2); $0.move(over: 1) })
        #expect(player.actions.isEmpty)
    }
}

struct TwoHandTests {
    private let left = CGPoint(x: 0.6, y: 0.5)
    private let right = CGPoint(x: 1.1, y: 0.5)

    @Test func pinchingWithBothHandsResizesAndNeverClicks() throws {
        var player = Player.awake()
        var a = HandScript(at: center, shape: .point, size: handSize)
        var b = HandScript(at: left, shape: .point, size: handSize, isRight: false)
        a.move(over: 0.4); b.move(over: 0.5)
        a.move(.pinch, over: 0.12); b.move(.pinch, over: 0.12)
        a.move(over: 0.4); b.move(over: 0.3)
        a.shift(by: CGVector(dx: 0.15, dy: 0), over: 0.6); b.shift(by: CGVector(dx: -0.15, dy: 0), over: 0.6)
        a.move(over: 0.2); b.move(over: 0.2)
        a.move(.point, over: 0.15); b.move(.point, over: 0.2)
        a.move(over: 0.4); b.move(over: 0.35)
        player.play(a, b)

        #expect(!player.actions.contains(where: isPress))
        #expect(player.actions.first == .resizeBegan)
        #expect(player.actions.last == .resizeEnded)
        let scales = player.actions.compactMap { if case .resizeChanged(let scale) = $0 { scale } else { nil } }
        #expect(try #require(scales.max()) > 1.5)
    }

    @Test func clickingStillWorksWithTheOtherHandInView() {
        var player = Player.awake()
        var a = HandScript(at: center, shape: .point, size: handSize)
        a.move(over: 0.4); a.move(.pinch, over: 0.1); a.move(over: 0.05); a.move(.point, over: 0.1); a.move(over: 0.4)
        let b = HandScript(at: left, shape: .fist, size: handSize, isRight: false)
        player.play(a, b)
        #expect(player.actions.filter(isPress).count == 1)
        #expect(player.actions.filter(isRelease).count == 1)
    }

    @Test func twoPalmsSwipeTogether() {
        var player = Player.awake()
        var a = HandScript(at: right, shape: .palm, size: handSize)
        var b = HandScript(at: left, shape: .palm, size: handSize, isRight: false)
        player.engine = GestureEngine()
        player.play(a, b, for: 1)
        player.events = []
        a.move(over: 0.4); b.move(over: 0.4)
        a.shift(by: CGVector(dx: -0.4, dy: 0), over: 0.25); b.shift(by: CGVector(dx: -0.4, dy: 0), over: 0.25)
        a.move(over: 0.4); b.move(over: 0.4)
        player.play(a, b)
        #expect(player.actions == [.swiped(.left, hands: 2)])
    }
}

struct SwipeTests {
    @Test(arguments: [
        (CGVector(dx: -0.4, dy: 0), SwipeDirection.left),
        (CGVector(dx: 0.4, dy: 0.02), .right),
        (CGVector(dx: 0.02, dy: -0.35), .up),
    ])
    func quickPalmSwipeCountsOnceEvenWhenTheHandComesBack(offset: CGVector, direction: SwipeDirection) {
        var player = Player.awake()
        player.play(script(.palm) {
            $0.move(over: 0.4)
            $0.shift(by: offset, over: 0.22)
            $0.move(over: 0.15)
            $0.shift(by: offset * -1, over: 0.3)
            $0.move(over: 0.5)
        })
        #expect(player.actions == [.swiped(direction, hands: 1)])
    }

    @Test func repeatedSwipesInOneDirectionAllCount() {
        var player = Player.awake()
        player.play(script(.palm) {
            for _ in 0..<3 {
                $0.move(over: 0.4)
                $0.shift(by: CGVector(dx: -0.4, dy: 0), over: 0.22)
                $0.move(over: 0.2)
                $0.shift(by: CGVector(dx: 0.4, dy: 0), over: 0.5)
            }
            $0.move(over: 0.3)
        })
        #expect(player.actions == Array(repeating: .swiped(.left, hands: 1), count: 3))
    }

    @Test func slowPalmMovementIsNotASwipe() {
        var player = Player.awake()
        player.play(script(.palm) { $0.shift(by: CGVector(dx: 0.4, dy: 0), over: 1.5); $0.shift(by: CGVector(dx: -0.6, dy: 0), over: 2) })
        #expect(player.actions.isEmpty)
    }
}

struct ScrollAndWindowTests {
    @Test func twoFingersScrollInOneDirectionAndLeaveTheCursorAlone() {
        var player = Player.awake()
        player.play(script(.twoFingers), for: 0.4)
        let cursor = player.engine.cursor
        player.events = []
        player.play(script(.twoFingers) { $0.shift(by: CGVector(dx: 0.03, dy: -0.2), over: 0.6); $0.move(over: 0.4) })
        let scrolls = player.actions.compactMap { if case .scrolled(let v) = $0 { v } else { nil } }
        #expect(scrolls.count == player.events.count)
        #expect(scrolls.allSatisfy { $0.dx == 0 })
        #expect(abs(scrolls.map(\.dy).reduce(0, +) + 1) < 0.15)
        #expect(player.engine.cursor == cursor)
    }

    @Test func threeFingersCarryAWindow() throws {
        var player = Player.awake()
        player.play(script(.palm) {
            $0.move(.threeFingers, over: 0.15)
            $0.move(over: 0.3)
            $0.shift(by: CGVector(dx: -0.4, dy: 0), over: 0.7)
            $0.move(over: 0.5)
            $0.move(.palm, over: 0.15)
            $0.move(over: 0.4)
        })
        try #require(player.actions.count == 2)
        guard case .windowGrabbed(let start) = player.actions[0], case .windowReleased(let end) = player.actions[1] else {
            Issue.record("Expected a window move, got \(player.actions)")
            return
        }
        #expect(abs(start.x - 0.5) < 0.05)
        #expect(end.x < 0.02)
    }
}

struct MediaTests {
    private func play(_ build: (inout HandScript) -> Void) -> [GestureEvent] {
        var player = Player.awake()
        player.play(script(.palm) { $0.move(.horns, over: 0.15); build(&$0) })
        return player.actions
    }

    @Test func holdingStillTogglesPlaybackOnce() {
        #expect(play { $0.move(over: 2.5) } == [.playPause])
    }

    @Test func repeatedFlicksEachSkipATrack() {
        let events = play {
            for _ in 0..<2 {
                $0.move(over: 0.4)
                $0.shift(by: CGVector(dx: 0.35, dy: 0), over: 0.2)
                $0.move(over: 0.2)
                $0.shift(by: CGVector(dx: -0.35, dy: 0), over: 0.5)
            }
        }
        #expect(events == [.trackSkipped(forward: true), .trackSkipped(forward: true)])
    }

    @Test func raisingTheHandTurnsTheVolumeUpWithoutPausing() {
        let events = play { $0.move(over: 0.2); $0.shift(by: CGVector(dx: 0, dy: -0.25), over: 0.8); $0.move(over: 1.5) }
        let changes = events.compactMap { if case .volumeChanged(let change) = $0 { change } else { nil } }
        #expect(changes.count == events.count)
        #expect(changes.reduce(0, +) > 0.2)
    }

    @Test(arguments: [(0.35, true), (-0.35, false)])
    func flickingSidewaysSkipsOneTrack(dx: Double, forward: Bool) {
        let events = play {
            $0.move(over: 0.3)
            $0.shift(by: CGVector(dx: dx, dy: 0), over: 0.2)
            $0.move(over: 0.15)
            $0.shift(by: CGVector(dx: -dx, dy: 0), over: 0.3)
            $0.move(over: 1.5)
        }
        #expect(events == [.trackSkipped(forward: forward)])
    }
}
