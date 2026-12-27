import CoreGraphics
import Foundation

public enum SwipeDirection: Sendable, Equatable {
    case left, right, up
}

/// Something the user did. Cursor positions are fractions of the screen, from the top left.
public enum GestureEvent: Sendable, Equatable {
    case activated
    case deactivated
    case cursorMoved(CGPoint)
    case pressBegan(CGPoint)
    case pressEnded(CGPoint)
    /// Distance in hand lengths.
    case scrolled(CGVector)
    case windowGrabbed(CGPoint)
    case windowReleased(CGPoint)
    case resizeBegan
    /// Size relative to when the resize began.
    case resizeChanged(CGFloat)
    case resizeEnded
    case swiped(SwipeDirection, hands: Int)
    /// Change in volume, where 1 is the full range.
    case volumeChanged(Double)
    case playPause
    case trackSkipped(forward: Bool)
}

public enum GestureMode: Sendable, Equatable {
    /// Ignoring everything except a still, open palm.
    case standby
    case ready
    case pointing
    case pressing
    case scrolling
    case movingWindow
    case resizing
    case media
}

/// Turns tracked hands into gestures. It never reads the clock, so the same frames always give the
/// same events.
public struct GestureEngine: Sendable {
    /// Higher values cover the screen with less hand movement.
    public var sensitivity: CGFloat = 1
    public var screenAspect: CGFloat = 1.6

    public private(set) var mode: GestureMode = .standby
    public private(set) var cursor = CGPoint(x: 0.5, y: 0.5)
    /// 0 to 1 while an open palm is waking the engine up.
    public private(set) var activationProgress: Double = 0
    public var primaryHand: Hand? { primary?.hand }
    public var secondaryHand: Hand? { secondary?.hand }

    private var primary: HandTrack?
    private var secondary: HandTrack?
    private var lastHandTime = 0.0
    private var lastFrameTime = 0.0
    private var armingSince: Double?
    private var restingSince: Double?

    private var region = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var cursorFilter = OneEuroFilter(minimumCutoff: 1, speedCoefficient: 7)
    private var cursorOffset = CGVector.zero
    private var hold: CursorHold = .free

    private var pinchIsPending = false
    private var pinchIsSpent = false
    private var resizeStart: CGFloat = 1

    private var scrollFilter = OneEuroFilter(minimumCutoff: 2, speedCoefficient: 6)
    private var scrollOrigin = CGPoint.zero
    private var scrollAxis: Axis?

    private var palmSwipe = SwipeDetector()
    private var media = MediaState()

    private enum Axis { case horizontal, vertical }

    /// Keeps the cursor from sliding off its target while the fingers close.
    private enum CursorHold {
        case free
        case held(from: CGPoint)
        /// The hand moved far enough to mean it, so the cursor follows even though the fingers are closed.
        case dragging
    }

    private struct MediaState {
        enum Action { case undecided, volume, skipping, finished }
        var action = Action.undecided
        var origin = CGPoint.zero
        var stillSince = 0.0
        var lastY: CGFloat = 0
        var swipe = SwipeDetector()
    }

    private enum Limit {
        static let activationHold = 0.6
        static let handLost = 0.25
        static let sleepWithoutHand = 2.0
        static let sleepWhileResting = 2.5
        static let secondPinchWait = 0.2
        static let reach: CGFloat = 3.4
        static let cursorHoldGap: CGFloat = 0.5
        static let dragDistance: CGFloat = 0.015
        static let playPauseHold = 1.0
    }

    public init() {}

    public mutating func update(_ frame: HandFrame) -> [GestureEvent] {
        let now = frame.time
        let dt = min(max(now - lastFrameTime, 0), 0.1)
        lastFrameTime = now
        var events: [GestureEvent] = []

        if assign(frame.hands, at: now) {
            // A different hand took over. Finish what the first one was doing, and don't let a pinch
            // that was already closed count as a new click.
            pinchIsPending = false
            if mode != .standby { change(to: .ready, &events) }
            pinchIsSpent = true
        }

        guard let track = primary else {
            activationProgress = 0
            armingSince = nil
            restingSince = nil
            pinchIsPending = false
            if mode != .standby {
                change(to: .ready, &events)
                if now - lastHandTime > Limit.sleepWithoutHand { events += deactivate() }
            }
            return events
        }
        // The hand vanished for a frame or two. Keep the current gesture going until it's really gone.
        guard track.lastSeen == now else { return events }

        if mode == .standby {
            arm(track, aspect: frame.aspect, at: now, &events)
            return events
        }

        if track.pose == .none, mode != .pressing {
            restingSince = restingSince ?? now
            if now - restingSince! > Limit.sleepWhileResting { return events + deactivate() }
        } else {
            restingSince = nil
        }

        if track.pose != .pinch {
            if pinchIsPending { tap(&events) }
            pinchIsSpent = false
        }
        if track.pose != .palm { palmSwipe.interrupt() }

        switch track.pose {
        case .point:
            change(to: .pointing, &events)
            moveCursor(track, at: now, dt: dt, &events)
        case .pinch:
            pinch(track, at: now, dt: dt, &events)
        case .twoFingers:
            scroll(track, at: now, &events)
        case .threeFingers:
            moveCursor(track, at: now, dt: dt, &events)
            change(to: .movingWindow, &events)
        case .palm:
            change(to: .ready, &events)
            if let direction = palmSwipe.update(track, at: now) {
                events.append(.swiped(direction, hands: secondary?.pose == .palm ? 2 : 1))
            }
        case .horns:
            controlMedia(track, at: now, &events)
        case .none:
            change(to: .ready, &events)
            // Fingers pass through unclear shapes while a pinch opens. Following the hand through
            // them keeps the cursor from pausing after every click.
            if now - track.poseSince < 0.3 { moveCursor(track, at: now, dt: dt, &events) }
        }
        return events
    }

    /// Ends any gesture in progress, so a mouse button or window never stays held.
    public mutating func deactivate() -> [GestureEvent] {
        guard mode != .standby else { return [] }
        var events: [GestureEvent] = []
        change(to: .ready, &events)
        mode = .standby
        primary = nil
        secondary = nil
        armingSince = nil
        restingSince = nil
        pinchIsPending = false
        pinchIsSpent = false
        activationProgress = 0
        events.append(.deactivated)
        return events
    }

    /// Where a hand lands on the screen, as a fraction from the top left. Can be outside 0 to 1.
    public func screenPosition(of hand: Hand) -> CGPoint { screenPoint(for: hand.anchor) }

    // MARK: - Hands

    /// Matches detected hands to the ones already being followed. Returns true when the second hand
    /// takes over from a lost first hand.
    private mutating func assign(_ hands: [Hand], at now: Double) -> Bool {
        var unclaimed = hands
        var isHandover = false
        if !hands.isEmpty { lastHandTime = now }

        func claim(_ track: inout HandTrack?) {
            guard let current = track else { return }
            let nearest = unclaimed.indices.min {
                unclaimed[$0].anchor.distance(to: current.hand.anchor)
                    < unclaimed[$1].anchor.distance(to: current.hand.anchor)
            }
            if let nearest, unclaimed[nearest].anchor.distance(to: current.hand.anchor) < current.size * 2.5 {
                track?.update(with: unclaimed.remove(at: nearest), at: now)
            } else if now - current.lastSeen > Limit.handLost {
                track = nil
            }
        }

        if mode == .standby, let current = primary, current.hand.pose() != .palm,
           hands.contains(where: { $0.pose() == .palm }) {
            primary = nil
            secondary = nil
        }
        claim(&primary)
        claim(&secondary)

        if primary == nil, let secondary {
            primary = secondary
            self.secondary = nil
            isHandover = true
        }
        unclaimed.sort { a, b in
            let aIsPalm = a.pose() == .palm, bIsPalm = b.pose() == .palm
            return aIsPalm != bIsPalm ? aIsPalm : a.size > b.size
        }
        if primary == nil, !unclaimed.isEmpty { primary = HandTrack(hand: unclaimed.removeFirst(), time: now) }
        if secondary == nil, !unclaimed.isEmpty { secondary = HandTrack(hand: unclaimed.removeFirst(), time: now) }
        return isHandover
    }

    // MARK: - Modes

    private mutating func change(to next: GestureMode, _ events: inout [GestureEvent]) {
        guard next != mode else { return }
        switch mode {
        case .pressing: events.append(.pressEnded(cursor))
        case .movingWindow: events.append(.windowReleased(cursor))
        case .resizing: events.append(.resizeEnded)
        default: break
        }
        mode = next
        switch next {
        case .pressing: events.append(.pressBegan(cursor))
        case .movingWindow: events.append(.windowGrabbed(cursor))
        case .resizing: events.append(.resizeBegan)
        default: break
        }
    }

    private mutating func arm(_ track: HandTrack, aspect: CGFloat, at now: Double, _ events: inout [GestureEvent]) {
        guard track.pose == .palm, track.hand.isUpright, track.velocity().length < SwipeDetector.stillSpeed else {
            armingSince = nil
            activationProgress = 0
            return
        }
        armingSince = armingSince ?? now
        activationProgress = min((now - armingSince!) / Limit.activationHold, 1)
        guard activationProgress >= 1 else { return }

        region = controlRegion(around: track, aspect: aspect)
        cursorFilter.reset()
        cursorOffset = .zero
        hold = .free
        cursor = clamped(cursorFilter.filter(screenPoint(for: track.hand.anchor), at: now))
        palmSwipe = SwipeDetector()
        armingSince = nil
        activationProgress = 0
        mode = .ready
        events += [.activated, .cursorMoved(cursor)]
    }

    // MARK: - Cursor

    /// The part of the camera view that maps to the whole screen. It is centered on wherever the
    /// user held up their palm, and sized to a comfortable reach.
    private func controlRegion(around track: HandTrack, aspect: CGFloat) -> CGRect {
        let size = track.size
        let width = min(Limit.reach * size / sensitivity, aspect * 0.8, 0.6 * screenAspect)
        let height = width / screenAspect
        // Leave room so fingertips and wrist stay in view at the edges of the screen.
        let x = Self.fit(track.hand.anchor.x, half: width / 2, in: (size * 0.5)...max(size * 0.5, aspect - size * 0.5))
        let y = Self.fit(track.hand.anchor.y, half: height / 2, in: (size * 1.1)...max(size * 1.1, 1 - size * 0.9))
        return CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
    }

    private static func fit(_ center: CGFloat, half: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        let low = range.lowerBound + half, high = range.upperBound - half
        return low < high ? min(max(center, low), high) : (range.lowerBound + range.upperBound) / 2
    }

    private func screenPoint(for anchor: CGPoint) -> CGPoint {
        CGPoint(x: (anchor.x - region.minX) / region.width, y: (anchor.y - region.minY) / region.height)
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
    }

    private mutating func moveCursor(_ track: HandTrack, at now: Double, dt: Double, _ events: inout [GestureEvent]) {
        let position = cursorFilter.filter(screenPoint(for: track.hand.anchor), at: now)
        let isClosing = track.pose == .pinch || (track.hand.pinchGap ?? 1) < Limit.cursorHoldGap

        switch hold {
        case .free where isClosing:
            hold = .held(from: position)
        case .held(let start) where isClosing:
            let moved = position - start
            if hypot(moved.dx, moved.dy / screenAspect) > Limit.dragDistance {
                hold = .dragging
                cursorOffset = cursor - position
            }
        case .held:
            hold = .free
            cursorOffset = cursor - position
        case .dragging where !isClosing:
            hold = .free
        default:
            break
        }

        if case .held = hold { return }
        // The held cursor drifted away from the hand. Ease back instead of jumping.
        if case .free = hold { cursorOffset = cursorOffset * exp(-dt / 0.25) }
        let next = clamped(position + cursorOffset)
        guard next != cursor else { return }
        cursor = next
        events.append(.cursorMoved(cursor))
    }

    private mutating func holdCursor(_ track: HandTrack, at now: Double) {
        hold = .held(from: cursorFilter.filter(screenPoint(for: track.hand.anchor), at: now))
    }

    // MARK: - Pinch

    private mutating func pinch(_ track: HandTrack, at now: Double, dt: Double, _ events: inout [GestureEvent]) {
        if mode == .resizing {
            if let other = secondary, other.pose == .pinch {
                let scale = pinchSpan(track, other) / resizeStart
                events.append(.resizeChanged(scale))
            } else {
                change(to: .ready, &events)
                pinchIsSpent = true
            }
            return
        }
        if mode == .pressing {
            moveCursor(track, at: now, dt: dt, &events)
            return
        }
        guard !pinchIsSpent else { return }

        if let other = secondary, other.pose == .pinch {
            pinchIsPending = false
            resizeStart = max(pinchSpan(track, other), 0.01)
            change(to: .resizing, &events)
        } else if secondary != nil, now - track.poseSince < Limit.secondPinchWait {
            // Both hands are up, so this may be the start of a two-handed resize. Clicking right
            // away would press whatever is under the cursor.
            if !pinchIsPending { holdCursor(track, at: now) }
            pinchIsPending = true
        } else {
            pinchIsPending = false
            holdCursor(track, at: now)
            change(to: .pressing, &events)
        }
    }

    private mutating func tap(_ events: inout [GestureEvent]) {
        pinchIsPending = false
        events += [.pressBegan(cursor), .pressEnded(cursor)]
    }

    private func pinchSpan(_ a: HandTrack, _ b: HandTrack) -> CGFloat {
        (a.hand.pinchPoint ?? a.hand.anchor).distance(to: b.hand.pinchPoint ?? b.hand.anchor)
    }

    // MARK: - Scroll

    private mutating func scroll(_ track: HandTrack, at now: Double, _ events: inout [GestureEvent]) {
        if mode != .scrolling {
            change(to: .scrolling, &events)
            scrollFilter.reset()
            scrollAxis = nil
            scrollOrigin = scrollFilter.filter(track.hand.anchor, at: now)
            return
        }
        let position = scrollFilter.filter(track.hand.anchor, at: now)
        let moved = (position - scrollOrigin) * (1 / track.size)
        if scrollAxis == nil {
            guard moved.length > 0.1 else { return }
            scrollAxis = abs(moved.dy) >= abs(moved.dx) ? .vertical : .horizontal
        }
        scrollOrigin = position
        events.append(.scrolled(scrollAxis == .vertical ? CGVector(dx: 0, dy: moved.dy) : CGVector(dx: moved.dx, dy: 0)))
    }

    // MARK: - Media

    private mutating func controlMedia(_ track: HandTrack, at now: Double, _ events: inout [GestureEvent]) {
        let anchor = track.hand.anchor
        if mode != .media {
            change(to: .media, &events)
            media = MediaState(origin: anchor, stillSince: now, lastY: anchor.y)
            return
        }
        if track.velocity().length > 0.5 { media.stillSince = now }

        switch media.action {
        case .undecided, .skipping:
            if let direction = media.swipe.update(track, at: now), direction != .up {
                media.action = .skipping
                events.append(.trackSkipped(forward: direction == .right))
            } else if media.action == .undecided {
                let moved = (anchor - media.origin) * (1 / track.size)
                if abs(moved.dy) > 0.35, abs(moved.dy) > abs(moved.dx) {
                    media.action = .volume
                    media.lastY = anchor.y
                } else if now - media.stillSince > Limit.playPauseHold {
                    media.action = .finished
                    events.append(.playPause)
                }
            }
        case .volume:
            let change = (media.lastY - anchor.y) / (track.size * 3)
            media.lastY = anchor.y
            if change != 0 { events.append(.volumeChanged(change)) }
        case .finished:
            break
        }
    }
}
