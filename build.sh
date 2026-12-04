#!/usr/bin/env bash
# Builds "Ghost Prompter.app" into ./build.
#   ./build.sh            build only
#   ./build.sh --install  build, then copy into /Applications (or ~/Applications)
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Ghost Prompter"
APP="build/$APP_NAME.app"
ARCH="$(uname -m)"
mkdir -p build

if [ ! -f build/AppIcon.icns ]; then
  echo "• Drawing the app icon"
  swiftc -O scripts/make_icon.swift -o build/make_icon
  ./build/make_icon build/icon_1024.png
  ICONSET=build/AppIcon.iconset
  rm -rf "$ICONSET" && mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d build/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o build/AppIcon.icns
fi

echo "• Compiling"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -swift-version 5 -O -target "$ARCH-apple-macos14.0" Sources/*.swift -o "$APP/Contents/MacOS/GhostPrompter"
cp Info.plist "$APP/Contents/Info.plist"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "✓ Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  DEST="/Applications"
  [ -w "$DEST" ] || DEST="$HOME/Applications"
  mkdir -p "$DEST"
  pkill -x GhostPrompter 2>/dev/null || true
  rm -rf "$DEST/$APP_NAME.app"
  cp -R "$APP" "$DEST/"
  echo "✓ Installed to $DEST/$APP_NAME.app"
fi
