#!/bin/zsh
# Takes the iPhone pictures for the README in the simulator, with made-up dictations. Needs ios/test.sh to have run once,
# because that turns the keyboard on.
set -euo pipefail
cd "${0:A:h}/.."
DEVICE=${1:-$(xcrun simctl list devices available | sed -nE 's/^ +iPhone 17 Pro \(([-0-9A-F]+)\).*/\1/p' | head -1)}
xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" >/dev/null
xcrun simctl status_bar "$DEVICE" override --time 9:41 --batteryLevel 100 --batteryState discharging --cellularBars 4 --wifiBars 3
rm -rf build/ios/screens.xcresult build/ios/screens
xcodebuild -project ios/WordFlow.xcodeproj -scheme WordFlow -destination "platform=iOS Simulator,id=$DEVICE" \
  -derivedDataPath build/ios -resultBundlePath build/ios/screens.xcresult CODE_SIGN_IDENTITY=- -only-testing:UITests/Screenshots test 2>&1 |
  grep -E "error:|Test Case.*(passed|failed)|\*\* TEST"
xcrun simctl status_bar "$DEVICE" clear
xcrun xcresulttool export attachments --path build/ios/screens.xcresult --output-path build/ios/screens >/dev/null
python3 -I - <<'EOF'
import json, os
folder = "build/ios/screens/"
for test in json.load(open(folder + "manifest.json")):
    for shot in test["attachments"]:
        if shot["exportedFileName"].endswith(".png"):
            os.rename(folder + shot["exportedFileName"], folder + shot["suggestedHumanReadableName"].split("_")[0] + ".png")
EOF
