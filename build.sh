#!/bin/zsh
# Usage: ./build.sh [--install]
set -e
cd "$(dirname "$0")"

APP="build/HDR Wallpaper.app"
BIN="$APP/Contents/MacOS/HDR Wallpaper"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

for arch in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -parse-as-library \
    -target $arch-apple-macos15.0 Sources/*.swift -o build/obj/$arch
done
lipo -create build/obj/arm64 build/obj/x86_64 -output "$BIN"

cp Info.plist "$APP/Contents/"
xcrun actool HDRWallpaper.icon --compile "$APP/Contents/Resources" \
  --app-icon HDRWallpaper --platform macosx --target-device mac \
  --minimum-deployment-target 15.0 --output-partial-info-plist /dev/null >/dev/null
codesign --force --sign - "$APP" 2>/dev/null
echo "Built $APP"

if [[ "$1" == "--install" ]]; then
  osascript -e 'quit app "HDR Wallpaper"' 2>/dev/null || true
  sleep 1
  rm -rf "/Applications/HDR Wallpaper.app"
  cp -R "$APP" /Applications/
  open "/Applications/HDR Wallpaper.app"
  echo "Installed to /Applications"
fi
