#!/bin/sh
# Builds build/Page.app.  ./build.sh [run|install]
set -e
cd "$(dirname "$0")"
swift build -c release --product Page
APP=build/Page.app
if [ ! -f build/Page.icns ]; then
  mkdir -p build
  swift scripts/icon.swift build/Page.iconset
  iconutil -c icns build/Page.iconset -o build/Page.icns
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Page" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp build/Page.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Built $APP"
case "$1" in
  run) open "$APP" ;;
  install) ditto "$APP" /Applications/Page.app && open /Applications/Page.app ;;
esac
