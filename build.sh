#!/bin/bash
# Builds ResourceMonitor.app with the Command Line Tools (no Xcode project needed).
# Usage: ./build.sh            -> build/ResourceMonitor.app
#        ./build.sh install    -> also copies it to /Applications and launches it
set -euo pipefail
cd "$(dirname "$0")"

APP="build/ResourceMonitor.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -parse-as-library -module-name ResourceMonitor \
  -target "$(uname -m)-apple-macos14.0" \
  -framework SwiftUI -framework AppKit -framework IOKit -framework CoreWLAN -framework ServiceManagement \
  Sources/*.swift -o "$APP/Contents/MacOS/ResourceMonitor"

cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"

if [[ "${1:-}" == "install" ]]; then
  pkill -x ResourceMonitor 2>/dev/null || true
  rm -rf /Applications/ResourceMonitor.app
  cp -R "$APP" /Applications/
  open /Applications/ResourceMonitor.app
  echo "Installed to /Applications and launched"
fi
