#!/bin/zsh
# Builds WordFlow and installs it on your iPhone. A free Apple account's installs last 7 days: run this again.
# The iPhone must be paired with Xcode, unlocked, and on the same Wi-Fi or a cable.
set -euo pipefail
cd "${0:A:h}/.."
TEAM=$(security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p')
[[ -n "$TEAM" ]] || { echo "No Apple Development certificate. Sign in to Xcode with your Apple account first."; exit 1; }
DEVICE=${1:-$(xcrun devicectl list devices --filter "hardwareProperties.deviceType == 'iPhone' AND hardwareProperties.reality == 'physical'" --hide-default-columns --columns Identifier --hide-headers | awk 'NR==1 {print $1}')}
[[ -n "$DEVICE" ]] || { echo "No iPhone found. Connect it and unlock it."; exit 1; }
xcodebuild -project ios/WordFlow.xcodeproj -scheme WordFlow -configuration Release -destination "generic/platform=iOS" \
  -derivedDataPath build/ios -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" -quiet build
xcrun devicectl device install app --device "$DEVICE" build/ios/Build/Products/Release-iphoneos/WordFlow.app
