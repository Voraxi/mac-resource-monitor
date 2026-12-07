#!/bin/bash
# Builds ResourceMonitor.app with the Command Line Tools (no Xcode project needed).
# Usage: ./build.sh            -> build/ResourceMonitor.app
#        ./build.sh install    -> also copies it to /Applications and launches it
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Resource Monitor.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -parse-as-library -module-name ResourceMonitor \
  -target "$(uname -m)-apple-macos14.0" -framework Charts \
  -framework SwiftUI -framework AppKit -framework IOKit -framework CoreWLAN -framework ServiceManagement \
  Sources/*.swift Shared/*.swift -o "$APP/Contents/MacOS/ResourceMonitor"

cp Info.plist "$APP/Contents/Info.plist"
cp Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"

if [[ "${1:-}" == "install" ]]; then
  pkill -x ResourceMonitor 2>/dev/null || true
  rm -rf "/Applications/Resource Monitor.app" /Applications/ResourceMonitor.app
  cp -R "$APP" /Applications/
  open "/Applications/Resource Monitor.app"
  echo "Installed to /Applications and launched"
fi
