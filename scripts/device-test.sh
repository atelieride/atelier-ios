#!/usr/bin/env bash
# The tests on your own iPhone: for a Mac without the iOS simulator runtime, and for what only a device has (the
# microphone's routes, voice processing, the phone locked). It is the third way onto a device, after
# try-local.sh --device and motion-perf.sh --device. It builds the Debug app with its unit tests and its UI test
# runner, signed for the team in Config/Local.xcconfig, and installs them on the named iPhone and no other. It runs the
# tests asked for and leaves the app there ("Atelier Local" replaces the Atelier installed; earlier pairings stay). The
# first run may register the UI test runner on that team's Apple Developer account, hence the provisioning flags.
# The iPhone: on the cable, unlocked and awake for the whole run, Developer Mode on, this Mac trusted; the UI tests
# also need Settings › Developer › Enable UI Automation. The unit tests run inside the app, with its keychain: they
# use services of their own and delete what they write.
#   scripts/device-test.sh <UDID or name>             the unit tests
#   scripts/device-test.sh <UDID or name> ui          the UI tests (the classes kept for their own scripts skip)
#   scripts/device-test.sh <UDID or name> all         both
#   scripts/device-test.sh <UDID or name> -only-testing:AtelierCoreTests/SharedGroupTests …
#                                                     the tests named, alone
#   --dry-run                                         says what it would build and run, then stops
# A name is looked up with devicectl (read only) and must name one iPhone. Result bundles and logs:
# build/device-tests/. One run at a time per checkout: they share build/DeviceTestData.
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="build/device-tests"

fail() { echo "error: $*" >&2; exit 1; }
say() { echo "$*" >&2; }
# shellcheck source=scripts/devices.sh
source scripts/devices.sh

device=""
mode=unit
named=()
dry=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry=1 ;;
    unit | ui | all) mode="$arg" ;;
    -only-testing:*) named+=("$arg") ;;
    -*) fail "Unknown option $arg (unit, ui, all, -only-testing:<test>, --dry-run)." ;;
    *)
      if [[ -z "$device" ]]; then device="$arg"
      else fail "Unknown argument $arg: the iPhone first, then unit, ui, all or -only-testing:<test>."; fi ;;
  esac
done
[[ -n "$device" ]] || fail "Which iPhone? scripts/device-test.sh <UDID or name> (as Xcode › Devices shows it)."

scope=()
if (( ${#named[@]} > 0 )); then
  scope=("${named[@]}")
else
  case "$mode" in
    unit) scope=(-only-testing:AtelierCoreTests) ;;
    ui) scope=(-only-testing:AtelierUITests) ;;
  esac
fi

team=$(signing_team)
udid=$(device_udid "$device" "$OUT") || fail "Which iPhone? \"$device\" (as Xcode › Devices shows it)."
where="\"$device\""
if [[ "$udid" != "$device" ]]; then where="\"$device\" ($udid)"; fi
# platform=iOS with an id never matches a simulator, and xcodebuild touches only the device it names.
destination="platform=iOS,id=$udid"
stamp=$(date +%Y%m%d-%H%M%S)
bundle="$OUT/Device-$stamp.xcresult"
common=(-project Atelier.xcodeproj -scheme Atelier -configuration Debug -destination "$destination"
  -derivedDataPath build/DeviceTestData -skipPackagePluginValidation -skipMacroValidation)
# Automatic signing may create the UI test runner's App ID and profile and register the device.
build=(xcodebuild build-for-testing "${common[@]}" -allowProvisioningUpdates -allowProvisioningDeviceRegistration)
run=(xcodebuild test-without-building "${common[@]}" -resultBundlePath "$bundle" -parallel-testing-enabled NO
  ${scope[@]+"${scope[@]}"})

if (( dry )); then
  echo "On $where, signed for ${team:-no team yet (Config/Local.xcconfig)}:"
  echo "  ${build[*]}"
  echo "  ${run[*]}"
  exit 0
fi
[[ -n "$team" ]] \
  || fail "No signing team: copy Config/Local.xcconfig.example to Config/Local.xcconfig and set DEVELOPMENT_TEAM."

mkdir -p "$OUT"
lock="$OUT/.lock"
mkdir "$lock" 2>/dev/null || fail "Another device-test.sh run holds $lock (remove it if none is running)."
trap 'rm -rf "$lock"' EXIT

log="$OUT/Device-$stamp.log"
say "Building the app and its tests for $where (log: $log)…"
"${build[@]}" >"$log" 2>&1 \
  || { grep -E "error:|\*\* " "$log" | tail -20 >&2
       fail "The build failed. Is $where connected and unlocked, and signed in to Xcode › Settings › Accounts?"; }
say "Testing on $where (results: $bundle)…"
"${run[@]}" 2>&1 | tee -a "$log" \
  | grep --line-buffered -E "Test [Cc]ase .*(passed|failed)|Test run with|✔|✘|error:|\*\* TEST" || true
[[ -d "$bundle" ]] || { tail -30 "$log" >&2; fail "No results: the run didn't start (log: $log)."; }
grep -q "\*\* TEST EXECUTE SUCCEEDED \*\*" "$log" || fail "Some tests failed (log: $log, results: $bundle)."
say "All passed."
