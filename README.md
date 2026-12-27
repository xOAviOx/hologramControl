# Hologram Control

Control your Mac from the air. The camera watches your hand, and a glowing overlay shows what it sees.
Video is analyzed on this Mac with Apple's Vision framework and is never saved or sent.

## Start

```bash
./build.sh
open "build/Hologram Control.app"
```

In the setup window, allow **Camera** and **Accessibility**. The app then lives in the menu bar as a hand icon.

Needs macOS 15 or later and Apple's Command Line Tools (`xcode-select --install`). Xcode isn't needed.

## Gestures

Hold your hand up with your palm facing the screen and your fingers pointing at the ceiling. Don't point at
the camera, because it can't tell a finger pointing straight at it from a curled one.

| Gesture | Result |
| --- | --- |
| Hold an open palm still | Wake it up. That spot becomes the middle of the screen |
| Point with one finger | Move the cursor |
| Pinch thumb and index finger | Click. Pinch twice to double-click |
| Pinch and move | Drag |
| Two fingers up, move | Scroll |
| Three fingers up, move | Carry the window under the cursor. Push it to the left, right, or top edge to snap |
| Pinch with both hands, pull apart | Resize the front window |
| Swipe an open palm left or right | Switch apps |
| Swipe both palms left or right | Switch desktops |
| Swipe an open palm up | Mission Control |
| Index and little fingers up | Raise or lower for volume, flick sideways to skip, hold still to play or pause |
| Close your hand or lower it | Put it to sleep after about two seconds |

Touching the trackpad or mouse always takes control back.

## If something isn't right

- **The overlay moves but the cursor doesn't:** turn Accessibility on for Hologram Control in System Settings >
  Privacy & Security. If it already looks on, remove it from the list and add it again.
- **The cursor moves too much or too little:** change Sensitivity in the menu bar.
- **Desktops don't switch:** turn on "Move left a space" and "Move right a space" in System Settings > Keyboard >
  Keyboard Shortcuts > Mission Control.
- **It keeps losing your hand:** add light in front of you, and keep your whole hand in view.
- **It asks for permission after every rebuild:** macOS ties permissions to the exact build unless the app is signed
  with a developer certificate.

It works on the main display only.

## Code

- `Sources/HologramCore`: hand detection and gesture logic. The limits to tune are in `Pose.swift` and
  `GestureEngine.swift`.
- `Sources/HologramControl`: the app, with its camera, system actions, overlay, and menu.
- `swift test` plays simulated hands through the gesture logic.
