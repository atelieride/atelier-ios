#!/usr/bin/env bash
# Runs the tests on the dedicated "Atelier Test" simulator (created on first use; no other simulator is touched).
#   scripts/test.sh          unit and UI tests
#   scripts/test.sh unit     AtelierCoreTests only
#   scripts/test.sh ui       AtelierUITests only
# Extra arguments go to xcodebuild, e.g. -only-testing:AtelierCoreTests/NoiseVectorTests
set -euo pipefail

cd "$(dirname "$0")/.."

SIMULATOR="Atelier Test"
DEVICE_TYPE="com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"

if ! xcrun simctl list devices | grep -q "    $SIMULATOR ("; then
  runtime=$(xcrun simctl list runtimes | awk '/^iOS / && /com.apple.CoreSimulator.SimRuntime.iOS-[0-9-]*$/ {id=$NF} END {print id}')
  echo "Creating the \"$SIMULATOR\" simulator on $runtime…"
  xcrun simctl create "$SIMULATOR" "$DEVICE_TYPE" "$runtime" >/dev/null
fi

scope=()
case "${1:-all}" in
  unit) scope=(-only-testing:AtelierCoreTests); shift ;;
  ui) scope=(-only-testing:AtelierUITests); shift ;;
  all) [[ $# -gt 0 ]] && shift ;;
  *) ;;
esac

exec xcodebuild test \
  -project Atelier.xcodeproj -scheme Atelier \
  -destination "platform=iOS Simulator,name=$SIMULATOR" \
  -derivedDataPath build/DerivedData \
  -resultBundlePath "build/Results-$(date +%Y%m%d-%H%M%S).xcresult" \
  -skipPackagePluginValidation -skipMacroValidation \
  -parallel-testing-enabled NO \
  ${scope[@]+"${scope[@]}"} "$@"
