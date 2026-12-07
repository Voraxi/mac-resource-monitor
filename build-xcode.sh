#!/bin/bash
# Full build with Xcode: the app plus its WidgetKit widgets (needs Xcode + XcodeGen,
# and an Apple ID in Xcode › Settings › Accounts; set your team in project.yml).
# Usage: ./build-xcode.sh           -> build only
#        ./build-xcode.sh install   -> build, copy to /Applications and launch
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
xcodegen generate -q
xcodebuild -project ResourceMonitor.xcodeproj -scheme ResourceMonitor -configuration Release \
  -derivedDataPath build/dd -allowProvisioningUpdates build | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
APP="build/dd/Build/Products/Release/Resource Monitor.app"
echo "Built $APP"
if [[ "${1:-}" == "install" ]]; then
  pkill -x ResourceMonitor 2>/dev/null || true
  rm -rf "/Applications/Resource Monitor.app"
  cp -R "$APP" /Applications/
  open "/Applications/Resource Monitor.app"
  echo "Installed to /Applications and launched"
fi
