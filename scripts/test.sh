#!/usr/bin/env bash
# Runs the tests on a free one of the two shared test simulators, "Atelier Test" or "Atelier Test 2" (iPhone 17 Pros,
# created on first use; scripts/simulators.sh): two runs, from two worktrees, can go at once; a third waits. No other
# simulator is touched.
# Usage:
#   scripts/test.sh [unit | ui] [xcodebuild arguments…]
#   scripts/test.sh          unit and UI tests
#   scripts/test.sh ui       UI tests
#   scripts/test.sh unit -only-testing:AtelierCoreTests/NoiseVectorTests
# The result bundle is build/Results-iphone-<time>.xcresult; scripts/screenshots.sh exports its screenshots.
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck source=scripts/simulators.sh
source scripts/simulators.sh

claim_simulator
trap release_simulator EXIT
udid="$SIMULATOR_UDID"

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

# Not exec: the simulator is freed once xcodebuild ends.
xcodebuild test \
  -project Atelier.xcodeproj -scheme Atelier \
  -destination "platform=iOS Simulator,id=$udid" \
  -derivedDataPath build/DerivedData \
  -resultBundlePath "build/Results-iphone-$(date +%Y%m%d-%H%M%S).xcresult" \
  -skipPackagePluginValidation -skipMacroValidation \
  -parallel-testing-enabled NO \
  ${scope[@]+"${scope[@]}"} "$@"
