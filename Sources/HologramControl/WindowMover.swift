import AppKit
import ApplicationServices

/// Moves and resizes other apps' windows through Accessibility. An actor because a busy app can take a
/// while to answer, and that must not freeze the overlay.
actor WindowMover {
    private var window: AXUIElement?

    /// Picks the window under `point`, or the frontmost window when `point` is nil. Returns its frame,
    /// or nil if there isn't one that can be moved.
    func grab(at point: CGPoint?) -> CGRect? {
        window = nil
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        // The list is ordered front to back.
        for info in list {
            guard info[kCGWindowLayer as String] as? Int == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let bounds = CGRect(windowInfo: info), bounds.width > 60, bounds.height > 60,
                  point.map(bounds.contains) ?? true
            else { continue }
            guard let match = findWindow(pid: pid, bounds: bounds), canMove(match) else { return nil }
            AXUIElementPerformAction(match, kAXRaiseAction as CFString)
            window = match
            return bounds
        }
        return nil
    }

    func setFrame(_ frame: CGRect, resizing: Bool) {
        guard let window else { return }
        set(kAXPositionAttribute, .cgPoint, frame.origin, on: window)
        guard resizing else { return }
        set(kAXSizeAttribute, .cgSize, frame.size, on: window)
        // Growing toward a screen edge can be refused until the window has moved, and moving can be
        // refused until it has shrunk. Setting the position again covers both.
        set(kAXPositionAttribute, .cgPoint, frame.origin, on: window)
    }

    private func findWindow(pid: pid_t, bounds: CGRect) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement]
        else { return nil }
        // Accessibility and the window list have no shared public identifier, so match by position.
        return windows.first { window in
            guard let origin: CGPoint = read(kAXPositionAttribute, .cgPoint, .zero, from: window),
                  let size: CGSize = read(kAXSizeAttribute, .cgSize, .zero, from: window)
            else { return false }
            return abs(origin.x - bounds.minX) < 3 && abs(origin.y - bounds.minY) < 3
                && abs(size.width - bounds.width) < 3 && abs(size.height - bounds.height) < 3
        }
    }

    private func canMove(_ window: AXUIElement) -> Bool {
        var isSettable = DarwinBoolean(false)
        let status = AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &isSettable)
        return status == .success && isSettable.boolValue
    }

    private func read<T: BitwiseCopyable>(_ attribute: String, _ type: AXValueType, _ empty: T, from element: AXUIElement) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var result = empty
        return AXValueGetValue(value as! AXValue, type, &result) ? result : nil
    }

    private func set<T: BitwiseCopyable>(_ attribute: String, _ type: AXValueType, _ value: T, on element: AXUIElement) {
        var value = value
        guard let boxed = AXValueCreate(type, &value) else { return }
        AXUIElementSetAttributeValue(element, attribute as CFString, boxed)
    }
}

/// The window currently being carried or resized. Sends only the newest frame, so a slow app skips
/// ahead instead of falling behind.
@MainActor
final class WindowSession {
    private(set) var frame: CGRect?
    /// The frame when the window was grabbed.
    private(set) var original: CGRect?

    private let mover = WindowMover()
    private var generation = 0
    private var pending: (frame: CGRect, resizing: Bool)?
    private var isSending = false
    private var isSimulated = false

    func grab(at point: CGPoint?) async -> Bool {
        generation += 1
        let current = generation
        end()
        pending = nil
        let found = await mover.grab(at: point)
        // The gesture may have ended, or a new one started, while the other app was answering.
        guard current == generation, let found else { return current != generation }
        original = found
        frame = found
        return true
    }

    func simulate(_ frame: CGRect) {
        generation += 1
        isSimulated = true
        original = frame
        self.frame = frame
    }

    func update(_ frame: CGRect, resizing: Bool) {
        guard original != nil, frame != self.frame else { return }
        self.frame = frame
        guard !isSimulated else { return }
        pending = (frame, resizing)
        sendNewest()
    }

    func release() {
        generation += 1
        end()
    }

    private func end() {
        original = nil
        frame = nil
        isSimulated = false
    }

    private func sendNewest() {
        guard !isSending, let next = pending else { return }
        pending = nil
        isSending = true
        Task {
            await mover.setFrame(next.frame, resizing: next.resizing)
            isSending = false
            sendNewest()
        }
    }
}
