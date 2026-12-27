import AppKit
import AVFoundation
import HologramCore
import Observation

enum Sensitivity: String, CaseIterable {
    case low, medium, high

    var title: String {
        switch self {
        case .low: "Low (bigger hand movements)"
        case .medium: "Medium"
        case .high: "High (smaller hand movements)"
        }
    }

    var value: CGFloat {
        switch self {
        case .low: 0.75
        case .medium: 1
        case .high: 1.35
        }
    }
}

/// Connects the camera, the gesture engine, the system actions, and the overlay.
@MainActor
@Observable
final class HologramController {
    enum Status: Equatable {
        case off
        case starting
        case asleep
        case awake
        case demo
        case failed(String)
    }

    private(set) var status = Status.off {
        didSet { if status != oldValue { onStatusChange?() } }
    }
    private(set) var cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
    private(set) var hasAccessibility = AXIsProcessTrusted()
    var sensitivity: Sensitivity {
        didSet {
            UserDefaults.standard.set(sensitivity.rawValue, forKey: "sensitivity")
            engine.sensitivity = sensitivity.value
        }
    }

    @ObservationIgnored var onStatusChange: (() -> Void)?

    @ObservationIgnored private let camera = CameraTracker()
    @ObservationIgnored private var engine = GestureEngine()
    @ObservationIgnored private let pointer = Pointer()
    @ObservationIgnored private let windows = WindowSession()
    @ObservationIgnored private var overlay: OverlayWindow?
    @ObservationIgnored private var demo: GestureDemo?
    @ObservationIgnored private var demoApp = 0
    @ObservationIgnored private var resumeAfterDemo = false
    @ObservationIgnored private var frameAspect: CGFloat = 16.0 / 9
    @ObservationIgnored private var lastFrame = 0.0
    @ObservationIgnored private var mouseMonitor: Any?

    @ObservationIgnored private var grabPoint = CGPoint.zero
    @ObservationIgnored private var snap: CGRect?
    @ObservationIgnored private var resizeScale: CGFloat = 1
    @ObservationIgnored private var resizeGoal: CGFloat = 1
    @ObservationIgnored private var volume: Double?
    @ObservationIgnored private var warnedAboutVolume = false

    private var isDemo: Bool { demo != nil }

    init() {
        sensitivity = UserDefaults.standard.string(forKey: "sensitivity").flatMap(Sensitivity.init) ?? .medium
        engine.sensitivity = sensitivity.value
        rebuildOverlay()

        let frames = camera.frames
        Task { [weak self] in
            for await frame in frames { self?.receive(frame) }
        }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.noticeRealMouse(event) }
        }
    }

    // MARK: - On and off

    var isOn: Bool { [.starting, .asleep, .awake].contains(status) }

    func start() async {
        guard !isOn else { return }
        endDemo()
        status = .starting
        if cameraAccess == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .video) }
        refreshPermissions()
        guard cameraAccess == .authorized else {
            status = .failed("Camera access is off")
            return
        }
        do {
            try await camera.start()
            // Turning it off while the camera was still starting wins.
            if status == .starting { status = .asleep } else { camera.stop() }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func stop() {
        camera.stop()
        apply(engine.deactivate())
        status = .off
    }

    func refreshPermissions() {
        let access = AVCaptureDevice.authorizationStatus(for: .video)
        if access != cameraAccess { cameraAccess = access }
        let trusted = AXIsProcessTrusted()
        if trusted != hasAccessibility { hasAccessibility = trusted }
    }

    func requestAccessibility() {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func rebuildOverlay() {
        overlay?.close()
        overlay = nil
        guard let screen = NSScreen.screens.first else { return }
        engine.screenAspect = screen.frame.width / screen.frame.height
        overlay = OverlayWindow(screen: screen) { [weak self] in self?.tick($0) }
        if engine.mode != .standby { overlay?.isRunning = true }
    }

    func playDemo() {
        guard !isDemo else { return }
        resumeAfterDemo = isOn
        if isOn { stop() }
        engine = GestureEngine()
        engine.screenAspect = screenSize.width / max(screenSize.height, 1)
        pointer.isLive = false
        demoApp = 0
        demo = GestureDemo()
        status = .demo
        overlay?.isRunning = true
    }

    private func endDemo() {
        guard isDemo else { return }
        apply(engine.deactivate())
        demo = nil
        engine.sensitivity = sensitivity.value
        pointer.isLive = true
        overlay?.view.setCaption(nil)
        status = .off
    }

    // MARK: - Frames

    private func receive(_ frame: HandFrame) {
        guard isOn, !isDemo else { return }
        lastFrame = ProcessInfo.processInfo.systemUptime
        frameAspect = frame.aspect
        apply(engine.update(frame))
        if engine.mode != .standby || engine.activationProgress > 0 { overlay?.isRunning = true }
        if status != .starting { status = engine.mode == .standby ? .asleep : .awake }
    }

    private func tick(_ dt: Double) {
        guard let overlay else { return }
        if demo != nil {
            apply(engine.update(demo!.advance(by: dt)))
            overlay.view.setCaption(demo!.caption)
            if demo!.isFinished {
                endDemo()
                if resumeAfterDemo { Task { await start() } }
            }
        } else if engine.mode != .standby, ProcessInfo.processInfo.systemUptime - lastFrame > 0.7 {
            // The camera stopped sending frames. Let go of everything rather than leave a button held.
            apply(engine.deactivate())
            if isOn { status = .asleep }
        }

        if engine.mode != .standby { pointer.tick(dt) }
        updateWindow(dt)
        if engine.mode != .media {
            volume = nil
            warnedAboutVolume = false
        }

        overlay.view.draw(scene(), dt: dt)
        if !overlay.view.isBusy, !isDemo { overlay.isRunning = false }
    }

    private func scene() -> OverlayScene {
        OverlayScene(
            mode: engine.mode,
            cursor: pointer.position,
            primary: engine.primaryHand,
            primaryPlace: engine.primaryHand.map(place) ?? .zero,
            secondary: engine.secondaryHand,
            secondaryPlace: engine.secondaryHand.map(place) ?? .zero,
            activation: engine.activationProgress,
            window: windows.frame,
            snap: snap
        )
    }

    private func place(_ hand: Hand) -> CGPoint {
        guard engine.mode != .standby else {
            return CGPoint(x: hand.anchor.x / frameAspect * screenSize.width, y: hand.anchor.y * screenSize.height)
        }
        let position = screenPoint(engine.screenPosition(of: hand))
        return CGPoint(
            x: min(max(position.x, 60), screenSize.width - 60),
            y: min(max(position.y, 100), screenSize.height - 100)
        )
    }

    /// Touching the trackpad or mouse always takes control back.
    private func noticeRealMouse(_ event: NSEvent) {
        guard !isDemo, engine.mode != .standby,
              event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Pointer.eventTag
        else { return }
        // Switching desktops sends mouse-moved events that don't actually move.
        if event.type == .mouseMoved, abs(event.deltaX) + abs(event.deltaY) < 3 { return }
        apply(engine.deactivate())
        if isOn { status = .asleep }
    }

    // MARK: - Gestures

    private func apply(_ events: [GestureEvent]) {
        for event in events { apply(event) }
    }

    private func apply(_ event: GestureEvent) {
        let view = overlay?.view
        switch event {
        case .activated:
            pointer.begin(at: screenPoint(engine.cursor))
            if isDemo || hasAccessibilityNow() {
                view?.showToast("Hand control on")
            } else {
                view?.showToast("Allow Accessibility in System Settings to control your Mac", for: 4)
            }
        case .deactivated:
            windows.release()
            snap = nil
            view?.showToast("Hand control asleep")

        case .cursorMoved(let point):
            pointer.move(to: screenPoint(point))
        case .pressBegan(let point):
            pointer.press(at: screenPoint(point))
            view?.ripple(at: pointer.position)
        case .pressEnded(let point):
            pointer.release(at: screenPoint(point))
        case .scrolled(let distance):
            pointer.scroll(by: distance * 700)

        case .windowGrabbed:
            grabPoint = pointer.position
            grabWindow(at: grabPoint)
        case .windowReleased:
            if let snap { windows.update(snap, resizing: true) }
            snap = nil
            windows.release()
        case .resizeBegan:
            resizeScale = 1
            resizeGoal = 1
            grabWindow(at: nil)
        case .resizeChanged(let scale):
            resizeGoal = scale
        case .resizeEnded:
            windows.release()

        case .swiped(let direction, let hands):
            view?.sweep(direction)
            swipe(direction, hands: hands)

        case .volumeChanged(let change):
            changeVolume(by: change)
        case .playPause:
            if !isDemo { MediaKey.playPause.press() }
            view?.showToast("Play / Pause")
        case .trackSkipped(let forward):
            if !isDemo { (forward ? MediaKey.next : .previous).press() }
            view?.showToast(forward ? "Next track" : "Previous track")
        }
    }

    private func hasAccessibilityNow() -> Bool {
        refreshPermissions()
        return hasAccessibility
    }

    /// Swiping pushes the current app or desktop away, so a swipe to the left brings in the next one.
    private func swipe(_ direction: SwipeDirection, hands: Int) {
        let view = overlay?.view
        switch (direction, hands) {
        case (.up, _):
            if !isDemo { Desktops.toggleMissionControl() }
            view?.showToast("Mission Control")
        case (_, 2):
            let isNext = direction == .left
            if isDemo || Desktops.move(isNext ? .right : .left) {
                view?.showToast(isNext ? "Next desktop" : "Previous desktop")
            } else {
                view?.showToast("Turn on Mission Control shortcuts in Keyboard settings", for: 4)
            }
        default:
            let offset = direction == .left ? 1 : -1
            if isDemo {
                let apps = AppSwitcher.openApps()
                guard !apps.isEmpty else { return }
                demoApp = (demoApp + offset + apps.count) % apps.count
                view?.showApps(apps.compactMap(\.icon), selected: demoApp)
            } else if let (apps, selected) = AppSwitcher.step(offset) {
                view?.showApps(apps.map { $0.icon ?? NSImage() }, selected: selected)
                view?.showToast(apps[selected].localizedName ?? "App")
            }
        }
    }

    private func changeVolume(by change: Double) {
        guard let current = volume ?? (isDemo ? 0.35 : Volume.level) else {
            if !warnedAboutVolume { overlay?.view.showToast("This sound output has no volume control", for: 2.5) }
            warnedAboutVolume = true
            return
        }
        let next = min(max(current + change, 0), 1)
        volume = next
        if !isDemo { Volume.level = next }
        overlay?.view.showVolume(next)
    }

    // MARK: - Windows

    private func grabWindow(at point: CGPoint?) {
        guard !isDemo else {
            let size = CGSize(width: screenSize.width * 0.36, height: screenSize.height * 0.42)
            let corner = point.map { CGPoint(x: $0.x - size.width / 2, y: $0.y - 60) }
                ?? CGPoint(x: (screenSize.width - size.width) / 2, y: (screenSize.height - size.height) / 2)
            windows.simulate(CGRect(origin: corner, size: size))
            return
        }
        Task {
            if await !windows.grab(at: point) { overlay?.view.showToast("No window here that can be moved") }
        }
    }

    private func updateWindow(_ dt: Double) {
        guard let original = windows.original else { return }
        switch engine.mode {
        case .movingWindow:
            let moved = pointer.position - grabPoint
            var frame = original.offsetBy(dx: moved.dx, dy: moved.dy)
            frame.origin.y = max(frame.origin.y, usableArea.minY)
            windows.update(frame, resizing: false)
            snap = snapArea(for: pointer.position)
        case .resizing:
            resizeScale += (resizeGoal - resizeScale) * (1 - exp(-dt / 0.05))
            windows.update(resized(original, by: resizeScale), resizing: true)
        default:
            break
        }
    }

    private func snapArea(for point: CGPoint) -> CGRect? {
        let area = usableArea
        let edge: CGFloat = 12
        if point.x < edge { return CGRect(x: area.minX, y: area.minY, width: area.width / 2, height: area.height) }
        if point.x > screenSize.width - edge { return CGRect(x: area.midX, y: area.minY, width: area.width / 2, height: area.height) }
        return point.y < edge ? area : nil
    }

    private func resized(_ original: CGRect, by scale: CGFloat) -> CGRect {
        let area = usableArea
        let width = min(max(original.width * scale, 320), area.width)
        let height = min(max(original.height * scale, 240), area.height)
        return CGRect(
            x: min(max(original.midX - width / 2, area.minX), area.maxX - width),
            y: min(max(original.midY - height / 2, area.minY), area.maxY - height),
            width: width, height: height
        ).integral
    }

    // MARK: - Screen

    private var screenSize: CGSize { overlay?.size ?? .zero }

    private func screenPoint(_ fraction: CGPoint) -> CGPoint {
        // The last point is still on screen; one past it isn't.
        CGPoint(x: fraction.x * (screenSize.width - 1), y: fraction.y * (screenSize.height - 1))
    }

    /// The main display without the menu bar and Dock, measured from the top left.
    private var usableArea: CGRect {
        guard let screen = NSScreen.screens.first else { return .zero }
        let visible = screen.visibleFrame
        return CGRect(x: visible.minX, y: screen.frame.height - visible.maxY, width: visible.width, height: visible.height)
    }
}
