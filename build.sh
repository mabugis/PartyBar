#!/bin/bash
# Builds PartyBar.app.
#   ./build.sh            build into ./build/PartyBar.app
#   ./build.sh --install  also copy to ~/Applications and (re)launch it
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -x /Library/Developer/CommandLineTools/usr/bin/swiftc ] && ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "The Swift compiler isn't installed yet. Opening Apple's Command Line Tools installer..."
  xcode-select --install 2>/dev/null || true
  echo "Click Install in the dialog, wait for it to finish, then run ./build.sh again."
  exit 1
fi

ARCH="$(uname -m)"
APP="build/PartyBar.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling..."
xcrun swiftc -O -swift-version 5 -parse-as-library \
  -target "$ARCH-apple-macos13" \
  -framework Cocoa -framework ServiceManagement \
  Sources/*.swift -o "$APP/Contents/MacOS/PartyBar"

cp Resources/Info.plist "$APP/Contents/Info.plist"

# The app draws its own icon: the original party parrot if it's been downloaded
# (./fetch-parrots.sh), otherwise the built-in drawn parrot.
CLASSIC="$HOME/Library/Application Support/PartyBar/Parrots/parrot.gif"
if [ -f "$CLASSIC" ]; then
  "$APP/Contents/MacOS/PartyBar" --export-iconset build/AppIcon.iconset "$CLASSIC"
else
  "$APP/Contents/MacOS/PartyBar" --export-iconset build/AppIcon.iconset
fi
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns" || echo "(skipped app icon)"

codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  DEST="$HOME/Applications/PartyBar.app"
  if pgrep -x PartyBar >/dev/null; then
    pkill -x PartyBar || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x PartyBar >/dev/null || break; sleep 0.3; done
  fi
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  open "$DEST"
  echo "Installed and launched $DEST"
fi
