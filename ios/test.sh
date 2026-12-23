#!/bin/zsh
# Runs the keyboard's typing tests in the simulator, after turning the keyboard on in its Settings.
set -euo pipefail
cd "${0:A:h}/.."
DEVICE=${1:-$(xcrun simctl list devices available | sed -nE 's/^ +iPhone 17 Pro \(([-0-9A-F]+)\).*/\1/p' | head -1)}
xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" >/dev/null
rm -rf build/ios/test.xcresult
xcodebuild -project ios/WordFlow.xcodeproj -scheme WordFlow -destination "platform=iOS Simulator,id=$DEVICE" \
  -derivedDataPath build/ios -resultBundlePath build/ios/test.xcresult CODE_SIGN_IDENTITY=- \
  -skip-testing:UITests/Screenshots test 2>&1 |
  grep -E "error:|Test Case|\*\* TEST|XCTAssert" || true
