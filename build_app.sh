#!/bin/zsh
# Builds "dist/BeneDisk.dmg". Usage: ./build_app.sh [--install]   (--install also copies the app to /Applications)
set -euo pipefail
cd "$(dirname "$0")"
NAME="BeneDisk"
APP="build/$NAME.app"
DMG="dist/$NAME.dmg"
mkdir -p build

if [ ! -f build/AppIcon.icns ] || [ packaging/make_icon.swift -nt build/AppIcon.icns ]; then
  echo "› Making icon…"
  swiftc packaging/make_icon.swift -o build/make_icon
  build/make_icon build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

echo "› Compiling…"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx13.0" Sources/*.swift -o build/BeneDisk

echo "› Assembling app…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/BeneDisk "$APP/Contents/MacOS/"
cp build/AppIcon.icns "$APP/Contents/Resources/"
cp packaging/Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"

echo "› Creating disk image…"
packaging/make_dmg.sh "$APP" "$DMG" "$NAME" "Dual-pane file manager for macOS"
echo "✓ Done: $(pwd)/$DMG"

if [[ "${1:-}" == "--install" ]]; then
  osascript -e "quit app \"$NAME\"" 2>/dev/null || true
  rm -rf "/Applications/$NAME.app"
  cp -R "$APP" /Applications/
  echo "✓ Installed: /Applications/$NAME.app"
fi
