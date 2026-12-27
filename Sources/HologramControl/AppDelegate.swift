import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let controller = HologramController()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var guide: NSWindow?
    private var resumeAfterSleep = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        controller.onStatusChange = { [weak self] in self?.updateIcon() }
        updateIcon()

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screensDidSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screensDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil)

        if CommandLine.arguments.contains("--demo") {
            controller.playDemo()
            return
        }
        // Never ask for the camera before the user has seen what it's for.
        if controller.cameraAccess == .authorized { Task { await controller.start() } }
        if controller.cameraAccess != .authorized || !controller.hasAccessibility { showGuide() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showGuide()
        return false
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        controller.rebuildOverlay()
    }

    @objc private func screensDidSleep() {
        resumeAfterSleep = controller.isOn
        controller.stop()
    }

    @objc private func screensDidWake() {
        if resumeAfterSleep { Task { await controller.start() } }
        resumeAfterSleep = false
    }

    // MARK: - Menu bar

    private func updateIcon() {
        let symbol = switch controller.status {
        case .off, .failed: "hand.raised.slash"
        case .starting, .asleep: "hand.raised"
        case .awake, .demo: "hand.raised.fill"
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: statusText)
    }

    private var statusText: String {
        switch controller.status {
        case .off: "Hand control is off"
        case .starting: "Starting the camera…"
        case .asleep: "Hold up an open palm to start"
        case .awake: "Hand control is on"
        case .demo: "Playing the demo"
        case .failed(let reason): reason
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        controller.refreshPermissions()
        menu.removeAllItems()
        menu.addItem(withTitle: statusText, action: nil, keyEquivalent: "")
        if !controller.hasAccessibility {
            menu.addItem(item("Allow Accessibility…", #selector(showGuide)))
        }
        menu.addItem(.separator())
        menu.addItem(item(controller.isOn ? "Turn Hand Control Off" : "Turn Hand Control On", #selector(toggle)))
        menu.addItem(item("Watch Gesture Demo", #selector(playDemo)))
        menu.addItem(item("Setup and Gestures…", #selector(showGuide)))

        let sensitivity = NSMenuItem(title: "Sensitivity", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for option in Sensitivity.allCases {
            let choice = item(option.title, #selector(chooseSensitivity))
            choice.representedObject = option.rawValue
            choice.state = option == controller.sensitivity ? .on : .off
            submenu.addItem(choice)
        }
        sensitivity.submenu = submenu
        menu.addItem(sensitivity)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Hologram Control", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func toggle() {
        if controller.isOn { controller.stop() } else { Task { await controller.start() } }
    }

    @objc private func playDemo() { controller.playDemo() }

    @objc private func chooseSensitivity(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let choice = Sensitivity(rawValue: raw) else { return }
        controller.sensitivity = choice
    }

    @objc private func showGuide() {
        if guide == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: GuideView(controller: controller)))
            window.title = "Hologram Control"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            guide = window
        }
        guide?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}
