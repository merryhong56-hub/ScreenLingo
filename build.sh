#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$DIR/ScreenLingo.app"
BUILD_APP="$DIR/.ScreenLingo.build.app"

cleanup() { rm -rf "$BUILD_APP"; }
trap cleanup EXIT

echo "运行发布前自测…"
"$DIR/Tools/RunSelfTests.sh"

# Build and sign to a temporary bundle. Keep the previous working app intact
# until compilation and signing both succeed.
rm -rf "$BUILD_APP"
mkdir -p "$BUILD_APP/Contents/MacOS" "$BUILD_APP/Contents/Resources"

echo "编译中…"
swiftc -swift-version 5 -O -target arm64-apple-macos26.0 \
  -framework Cocoa -framework AppKit -framework Vision -framework ScreenCaptureKit \
  -framework Translation -framework NaturalLanguage -framework SwiftUI \
  -framework ApplicationServices -framework Carbon -framework Security \
  "$DIR"/Sources/*.swift \
  -o "$BUILD_APP/Contents/MacOS/ScreenTranslator"

cp "$DIR/Info.plist" "$BUILD_APP/Contents/Info.plist"
if [ -f "$DIR/AppIcon.icns" ]; then
  cp "$DIR/AppIcon.icns" "$BUILD_APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$BUILD_APP/Contents/Info.plist" 2>/dev/null || true
fi

codesign --force --sign - "$BUILD_APP"
rm -rf "$APP"
mv "$BUILD_APP" "$APP"
trap - EXIT
echo "完成：$APP"
