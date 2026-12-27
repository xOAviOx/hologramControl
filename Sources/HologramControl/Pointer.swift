import AppKit
import HologramCore

/// Moves the Mac's cursor, clicks, and scrolls. Positions are in points from the top left of the main
/// display, which is what `CGEvent` uses.
@MainActor
final class Pointer {
    /// Marks events made by this app, so they can be told apart from the real trackpad.
    static let eventTag: Int64 = 0x484F_4C4F

    /// When false the pointer animates but never touches the real cursor. Used by the demo.
    var isLive = true
    private(set) var position = CGPoint.zero

    private var target = CGPoint.zero
    private var isPressed = false
    private var clickCount: Int64 = 1
    private var lastPress: (time: TimeInterval, place: CGPoint)?
    private var pendingScroll = CGVector.zero
    private let source: CGEventSource?

    init() {
        source = CGEventSource(stateID: .hidSystemState)
        // The default briefly blocks the real trackpad after every synthetic event.
        source?.localEventsSuppressionInterval = 0
    }

    func begin(at point: CGPoint) {
        position = isLive ? CGEvent(source: nil)?.location ?? point : point
        target = point
        pendingScroll = .zero
        lastPress = nil
    }

    func move(to point: CGPoint) {
        target = point
    }

    func press(at point: CGPoint) {
        jump(to: point)
        let now = ProcessInfo.processInfo.systemUptime
        if let lastPress, now - lastPress.time < NSEvent.doubleClickInterval, lastPress.place.distance(to: point) < 12 {
            clickCount += 1
        } else {
            clickCount = 1
        }
        lastPress = (now, point)
        isPressed = true
        post(.leftMouseDown)
    }

    func release(at point: CGPoint) {
        guard isPressed else { return }
        jump(to: point)
        isPressed = false
        post(.leftMouseUp)
    }

    func scroll(by distance: CGVector) {
        pendingScroll.dx += distance.dx
        pendingScroll.dy += distance.dy
    }

    /// The camera runs at 30 frames a second. Gliding toward each new position keeps motion smooth on
    /// faster displays.
    func tick(_ dt: Double) {
        let step = (target - position) * (1 - exp(-dt / 0.03))
        if step.length > 0.1 { moveCursor(to: position + step) }

        let share = pendingScroll * (1 - exp(-dt / 0.06))
        let x = share.dx.rounded(.towardZero), y = share.dy.rounded(.towardZero)
        guard x != 0 || y != 0 else { return }
        pendingScroll.dx -= x
        pendingScroll.dy -= y
        guard isLive, let event = CGEvent(
            scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
            wheel1: Int32(y), wheel2: Int32(x), wheel3: 0
        ) else { return }
        send(event)
    }

    private func jump(to point: CGPoint) {
        target = point
        if position != point { moveCursor(to: point) }
    }

    private func moveCursor(to point: CGPoint) {
        let delta = point - position
        position = point
        post(isPressed ? .leftMouseDragged : .mouseMoved, delta: delta)
    }

    private func post(_ type: CGEventType, delta: CGVector = .zero) {
        guard isLive, let event = CGEvent(
            mouseEventSource: source, mouseType: type, mouseCursorPosition: position, mouseButton: .left
        ) else { return }
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.dx.rounded()))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.dy.rounded()))
        if type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: clickCount) }
        send(event)
    }

    private func send(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: Self.eventTag)
        event.post(tap: .cghidEventTap)
    }
}
