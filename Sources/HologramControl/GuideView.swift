import SwiftUI

struct GuideView: View {
    let controller: HologramController

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            setup
            Divider()
            gestures
            HStack {
                Text("Touch the trackpad at any time to take control back.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Watch Demo") { controller.playDemo() }
                    .disabled(controller.status == .demo)
                Button(controller.isOn ? "Turn Off" : "Turn On") {
                    if controller.isOn { controller.stop() } else { Task { await controller.start() } }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 640)
        .task {
            // macOS doesn't announce when Accessibility access changes.
            while !Task.isCancelled {
                controller.refreshPermissions()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Setup").font(.title2.bold())
            PermissionRow(
                title: "Camera",
                detail: "Sees your hands. Video is analyzed on this Mac and never saved or sent.",
                isAllowed: controller.cameraAccess == .authorized
            ) {
                if controller.cameraAccess == .notDetermined {
                    Task { await controller.start() }
                } else {
                    openSettings("Privacy_Camera")
                }
            }
            PermissionRow(
                title: "Accessibility",
                detail: "Lets your gestures move the cursor, click, and control windows.",
                isAllowed: controller.hasAccessibility
            ) {
                controller.requestAccessibility()
            }
            if case .failed(let reason) = controller.status {
                Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
    }

    private var gestures: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Gestures").font(.title2.bold())
            Text("Hold your hand up with your palm facing the screen and your fingers pointing at the ceiling.")
                .foregroundStyle(.secondary)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 9) {
                ForEach(Self.list, id: \.0) { gesture, result in
                    GridRow {
                        Text(gesture).fontWeight(.medium)
                        Text(result).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private static let list = [
        ("Hold an open palm still", "Wake it up"),
        ("Point with one finger", "Move the cursor"),
        ("Pinch thumb and index finger", "Click. Pinch twice to double-click"),
        ("Pinch and move", "Drag"),
        ("Two fingers up, move", "Scroll"),
        ("Three fingers up, move", "Carry the window under the cursor. Push it to an edge to snap"),
        ("Pinch with both hands, pull apart", "Resize the front window"),
        ("Swipe an open palm left or right", "Switch apps"),
        ("Swipe both palms left or right", "Switch desktops"),
        ("Swipe an open palm up", "Mission Control"),
        ("Index and little fingers up", "Raise or lower for volume, flick sideways to skip, hold still to play or pause"),
        ("Close your hand or lower it", "Put it to sleep"),
    ]

    private func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let isAllowed: Bool
    let allow: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isAllowed ? "checkmark.circle.fill" : "circle.dashed")
                .font(.title2)
                .foregroundStyle(isAllowed ? .green : .secondary)
                .accessibilityLabel(isAllowed ? "Allowed" : "Not allowed yet")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !isAllowed { Button("Allow…", action: allow) }
        }
    }
}
