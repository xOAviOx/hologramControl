import AppKit

/// A see-through panel over the main display. Clicks pass straight through it.
@MainActor
final class OverlayWindow {
    let view: OverlayView
    private let panel: NSPanel
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private let onTick: (Double) -> Void

    /// Size of the main display in points.
    var size: CGSize { view.bounds.size }

    init(screen: NSScreen, onTick: @escaping (Double) -> Void) {
        self.onTick = onTick
        view = OverlayView(frame: CGRect(origin: .zero, size: screen.frame.size), scale: screen.backingScaleFactor)
        panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.setFrame(screen.frame, display: false)

        let link = view.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        link.isPaused = true
        self.link = link
    }

    var isRunning: Bool {
        get { link?.isPaused == false }
        set {
            guard newValue != isRunning else { return }
            link?.isPaused = !newValue
            lastTimestamp = nil
            if newValue { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
        }
    }

    func close() {
        link?.invalidate()
        link = nil
        panel.close()
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = lastTimestamp.map { min(link.timestamp - $0, 0.1) } ?? 1.0 / 60
        lastTimestamp = link.timestamp
        onTick(dt)
    }
}
