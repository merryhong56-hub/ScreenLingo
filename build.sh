#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$DIR/ScreenLingo.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "编译中…"
swiftc -swift-version 5 -O -target arm64-apple-macos26.0 \
  -framework Cocoa -framework AppKit -framework Vision -framework ScreenCaptureKit \
  -framework Translation -framework NaturalLanguage -framework SwiftUI \
  -framework ApplicationServices -framework Carbon \
  "$DIR"/Sources/*.swift \
  -o "$APP/Contents/MacOS/ScreenTranslator"

cp "$DIR/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$DIR/AppIcon.icns" ]; then
  cp "$DIR/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
fi

codesign --force --sign - "$APP"
echo "完成：$APP"
