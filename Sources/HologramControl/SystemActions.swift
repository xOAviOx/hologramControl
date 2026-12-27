import AppKit
import AudioToolbox

enum MediaKey: Int {
    case playPause = 16
    case next = 17
    case previous = 18

    @MainActor
    func press() {
        for isDown in [true, false] {
            let state = isDown ? 0xA : 0xB
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                timestamp: 0, windowNumber: 0, context: nil,
                subtype: 8, data1: rawValue << 16 | state << 8, data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

@MainActor
enum Desktops {
    enum Direction { case left, right }

    /// macOS has no public call for switching desktops, so this presses the shortcut from System
    /// Settings > Keyboard > Keyboard Shortcuts > Mission Control. Returns false if it's turned off.
    static func move(_ direction: Direction) -> Bool {
        let id = direction == .left ? "79" : "81"
        let shortcuts = UserDefaults(suiteName: "com.apple.symbolichotkeys")?
            .dictionary(forKey: "AppleSymbolicHotKeys")
        let shortcut = shortcuts?[id] as? [String: Any]
        if let isEnabled = shortcut?["enabled"] as? Bool, !isEnabled { return false }

        var keyCode: CGKeyCode = direction == .left ? 123 : 124
        var flags: CGEventFlags = [.maskControl, .maskSecondaryFn]
        if let value = shortcut?["value"] as? [String: Any], let parameters = value["parameters"] as? [Int],
           parameters.count == 3, let code = CGKeyCode(exactly: parameters[1]) {
            keyCode = code
            flags = CGEventFlags(rawValue: UInt64(parameters[2]))
        }
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: isDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
        return true
    }

    static func toggleMissionControl() {
        let url = URL(filePath: "/System/Applications/Mission Control.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

@MainActor
enum AppSwitcher {
    /// Apps with at least one real window, in an order that doesn't change as you switch between them.
    static func openApps() -> [NSRunningApplication] {
        let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let owners = Set(windows.compactMap { window -> pid_t? in
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = CGRect(windowInfo: window), bounds.width > 100, bounds.height > 100
            else { return nil }
            return window[kCGWindowOwnerPID as String] as? pid_t
        })
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && owners.contains($0.processIdentifier) }
            .sorted { $0.processIdentifier < $1.processIdentifier }
    }

    static func step(_ offset: Int) -> (apps: [NSRunningApplication], selected: Int)? {
        let apps = openApps()
        guard !apps.isEmpty else { return nil }
        let current = apps.firstIndex { $0.isActive } ?? (offset > 0 ? -1 : 0)
        let next = (current + offset + apps.count) % apps.count
        activate(apps[next])
        return (apps, next)
    }

    private static func activate(_ app: NSRunningApplication) {
        // Since macOS 14, a background app's plain activate() request can be ignored. Setting the
        // accessibility attribute isn't.
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        let result = AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if result != .success { app.activate() }
    }
}

@MainActor
enum Volume {
    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static var output: AudioObjectID? {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    /// 0 to 1, or nil when the current output has no volume control, as with many HDMI displays.
    static var level: Double? {
        get {
            guard let output else { return nil }
            var address = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            let status = AudioObjectGetPropertyData(output, &address, 0, nil, &size, &value)
            return status == noErr ? Double(value) : nil
        }
        set {
            guard let output, let newValue else { return }
            var value = Float32(min(max(newValue, 0), 1))
            var address = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
            AudioObjectSetPropertyData(output, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)

            var mute: UInt32 = value == 0 ? 1 : 0
            var muteAddress = self.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
            var canMute = DarwinBoolean(false)
            if AudioObjectIsPropertySettable(output, &muteAddress, &canMute) == noErr, canMute.boolValue {
                AudioObjectSetPropertyData(output, &muteAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &mute)
            }
        }
    }
}

extension CGRect {
    init?(windowInfo: [String: Any]) {
        guard let bounds = windowInfo[kCGWindowBounds as String] as? NSDictionary else { return nil }
        self.init(dictionaryRepresentation: bounds)
    }
}
