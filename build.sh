#!/bin/bash
# Builds PartyBar.app as a universal app (Apple silicon + Intel).
#   ./build.sh            build into ./build/PartyBar.app
#   ./build.sh --install  also copy to ~/Applications and (re)launch it
#   ./build.sh --dmg      also make build/PartyBar-<version>.dmg for GitHub Releases
set -euo pipefail
cd "$(dirname "$0")"

INSTALL=false
DMG=false
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=true ;;
    --dmg) DMG=true ;;
    *) echo "Unknown option: $arg"; exit 1 ;;
  esac
done

if [ ! -x /Library/Developer/CommandLineTools/usr/bin/swiftc ] && ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "The Swift compiler isn't installed yet. Opening Apple's Command Line Tools installer..."
  xcode-select --install 2>/dev/null || true
  echo "Click Install in the dialog, wait for it to finish, then run ./build.sh again."
  exit 1
fi

APP="build/PartyBar.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for ARCH in arm64 x86_64; do
  echo "Compiling for $ARCH..."
  xcrun swiftc -O -swift-version 5 -parse-as-library \
    -target "$ARCH-apple-macos13" \
    -framework Cocoa -framework ServiceManagement \
    Sources/*.swift -o "build/PartyBar-$ARCH"
done
lipo -create build/PartyBar-arm64 build/PartyBar-x86_64 -output "$APP/Contents/MacOS/PartyBar"
rm build/PartyBar-arm64 build/PartyBar-x86_64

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

if $DMG; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
  STAGE="build/dmg"
  IMAGE="build/PartyBar-$VERSION.dmg"
  rm -rf "$STAGE" "$IMAGE"
  mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"   # drag the app onto this to install
  hdiutil create -volname "Party Bar $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$IMAGE" >/dev/null
  rm -rf "$STAGE"
  echo "Made $IMAGE"
fi

if $INSTALL; then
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
