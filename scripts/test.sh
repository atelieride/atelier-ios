#!/usr/bin/env bash
# Runs the tests on one of the two dedicated simulators (no other simulator is touched):
#   "Atelier Test"      an iPhone 17 Pro, the default; created on first use
#   "Atelier Test Duo"  an iPhone Duo (--duo); it must exist already
# Usage:
#   scripts/test.sh [--duo] [unit | ui] [xcodebuild arguments…]
#   scripts/test.sh          unit and UI tests on "Atelier Test"
#   scripts/test.sh --duo ui UI tests on "Atelier Test Duo"
#   scripts/test.sh unit -only-testing:AtelierCoreTests/NoiseVectorTests
# The result bundle is build/Results-<iphone|duo>-<time>.xcresult; scripts/screenshots.sh exports its screenshots.
set -euo pipefail

cd "$(dirname "$0")/.."

SIMULATOR="Atelier Test"
DEVICE_TYPE="com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"
tag=iphone
if [[ "${1:-}" == "--duo" ]]; then
  SIMULATOR="Atelier Test Duo"
  tag=duo
  shift
fi

if ! xcrun simctl list devices | grep -q "    $SIMULATOR ("; then
  if [[ $tag == duo ]]; then
    echo "error: the \"$SIMULATOR\" simulator doesn't exist; create it with the iPhone Duo device type first." >&2
    exit 1
  fi
  runtime=$(xcrun simctl list runtimes | awk '/^iOS / && /com.apple.CoreSimulator.SimRuntime.iOS-[0-9-]*$/ {id=$NF} END {print id}')
  echo "Creating the \"$SIMULATOR\" simulator on $runtime…"
  xcrun simctl create "$SIMULATOR" "$DEVICE_TYPE" "$runtime" >/dev/null
fi
# By UDID: "Atelier Test" is also a prefix of "Atelier Test Duo".
udid=$(xcrun simctl list devices | grep "    $SIMULATOR (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')

# A test run is never heard: a simulator plays its sounds through the Mac's speakers. Keyboard clicks go off before
# any test types (the notification payloads the tests send carry no sound either).
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1 || true
for setting in keyboard keyboard-audio; do
  xcrun simctl spawn "$udid" defaults write com.apple.preferences.sounds "$setting" -bool NO
done

scope=()
case "${1:-all}" in
  unit) scope=(-only-testing:AtelierCoreTests); shift ;;
  ui) scope=(-only-testing:AtelierUITests); shift ;;
  all) [[ $# -gt 0 ]] && shift ;;
  *) ;;
esac

exec xcodebuild test \
  -project Atelier.xcodeproj -scheme Atelier \
  -destination "platform=iOS Simulator,id=$udid" \
  -derivedDataPath build/DerivedData \
  -resultBundlePath "build/Results-$tag-$(date +%Y%m%d-%H%M%S).xcresult" \
  -skipPackagePluginValidation -skipMacroValidation \
  -parallel-testing-enabled NO \
  ${scope[@]+"${scope[@]}"} "$@"
