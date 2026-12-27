#!/bin/bash
# Builds "build/Hologram Control.app". Only needs Apple's Command Line Tools, not Xcode.
set -euo pipefail
cd "$(dirname "$0")"

ID=local.hologramcontrol
APP="build/Hologram Control.app"

code_hash() { codesign -dvvv "$APP" 2>&1 | sed -n 's/^CDHash=//p'; }
old_hash=$([ -d "$APP" ] && code_hash || true)

swift build -c release --product HologramControl

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/HologramControl "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
# iCloud and Finder tag files on the Desktop with attributes that codesign refuses to sign.
xattr -cr "$APP"
codesign --force --sign - --identifier "$ID" "$APP"

# Without a paid developer certificate, macOS ties permissions to this exact build. After a change the old
# ones look allowed in System Settings but don't work, so clear them and let the app ask again.
if [ -n "$old_hash" ] && [ "$old_hash" != "$(code_hash)" ]; then
    tccutil reset Accessibility "$ID" >/dev/null || true
    tccutil reset Camera "$ID" >/dev/null || true
    echo "The app changed, so macOS will ask for Camera and Accessibility access again."
fi
echo "Built $PWD/$APP"
