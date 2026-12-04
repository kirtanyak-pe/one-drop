#!/bin/bash
# Builds a universal (Apple silicon + Intel) "One Drop.app" into build/, for macOS 13 or later.
#   ./build.sh           build the app
#   ./build.sh install   also copy it to ~/Applications
#   ./build.sh dmg       also make build/One-Drop.dmg to install on other Macs
set -euo pipefail
cd "$(dirname "$0")"

MIN=13.0
for arch in arm64 x86_64; do
  swift build -c release --triple "$arch-apple-macosx$MIN" --scratch-path ".build/$arch"
done

APP="build/One Drop.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/OneDrop" \
  .build/arm64/release/OneDrop .build/x86_64/release/OneDrop
strip -x "$APP/Contents/MacOS/OneDrop"
cp Resources/Info.plist "$APP/Contents/"
[ -f Resources/AppIcon.icns ] || scripts/make-icon.sh
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --timestamp=none -s - "$APP"
echo "built $APP ($(lipo -archs "$APP/Contents/MacOS/OneDrop"))"

case "${1:-}" in
  install)
    pkill -x OneDrop 2>/dev/null && sleep 1 || true
    rm -rf "$HOME/Applications/One Drop.app"
    cp -R "$APP" "$HOME/Applications/"
    echo "installed ~/Applications/One Drop.app"
    ;;
  dmg)
    STAGE="build/dmg"
    rm -rf "$STAGE" build/One-Drop.dmg
    mkdir -p "$STAGE"
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    cp Resources/HOW-TO-OPEN.txt "$STAGE/How to open.txt"
    hdiutil create -volname "One Drop" -srcfolder "$STAGE" -fs HFS+ -format UDZO \
      -imagekey zlib-level=9 -ov build/One-Drop.dmg >/dev/null
    rm -rf "$STAGE"
    echo "made build/One-Drop.dmg ($(du -h build/One-Drop.dmg | cut -f1))"
    ;;
esac
