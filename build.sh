#!/bin/zsh
# Builds build/WordFlow.app. Pass --install to copy it to /Applications and launch it.
set -euo pipefail
cd "${0:A:h}"
APP=build/WordFlow.app

swift build -c release --product WordFlow
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/WordFlow" "$APP/Contents/MacOS/WordFlow"
cp Resources/Info.plist "$APP/Contents/Info.plist"

if [[ ! -f build/AppIcon.icns || tools/make-icon.swift -nt build/AppIcon.icns ]]; then
  rm -rf build/AppIcon.iconset
  swift tools/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# A real certificate keeps the microphone and Accessibility permissions across rebuilds;
# an ad-hoc signature makes macOS ask again every time.
IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --options runtime --entitlements Resources/WordFlow.entitlements --sign "${IDENTITY:--}" "$APP"
echo "built $APP"

if [[ "${1:-}" == "--install" ]]; then
  if pkill -x WordFlow; then
    for _ in {1..50}; do pgrep -x WordFlow >/dev/null || break; sleep 0.1; done
  fi
  rm -rf /Applications/WordFlow.app
  cp -R "$APP" /Applications/WordFlow.app
  open /Applications/WordFlow.app
  echo "installed and launched /Applications/WordFlow.app"
fi
