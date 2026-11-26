#!/usr/bin/env bash
# Runs the tests on the shared test simulators (scripts/simulators.sh): it waits for one, takes up to two more that
# are free at that moment, builds once and shares the tests out across them by their known durations
# (scripts/ui_tests.py), so they finish close together. One merged result bundle,
# build/Results-iphone-<time>.xcresult (scripts/screenshots.sh exports its screenshots); each simulator's whole log
# is in build/Shards-<time>/. Two runs from one worktree never go at once: they share its build/.
# Usage:
#   scripts/test.sh               unit and UI tests: the full run, before merging
#   scripts/test.sh affected      unit tests and the UI tests of what this branch changed since main (while iterating)
#   scripts/test.sh ui            UI tests
#   scripts/test.sh unit          unit tests, on one simulator
#   scripts/test.sh -only-testing:AtelierUITests/AtelierUITests/testNewSession   the tests named, on one simulator
#   ATELIER_TEST_SIMULATORS=1 scripts/test.sh    at most this many simulators (default 3)
# Other xcodebuild arguments go to every test run.
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck source=scripts/simulators.sh
source scripts/simulators.sh

mode=all
case "${1:-}" in
  all | ui | unit | affected) mode="$1"; shift ;;
esac
named=0
for arg in "$@"; do [[ "$arg" == -only-testing* ]] && named=1; done

# A test run is never heard: a simulator plays its sounds through the Mac's speakers. Keyboard clicks go off before
# any test types (the notification payloads the tests send carry no sound either).
quiet_simulator() {
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b >/dev/null 2>&1 || true
  local setting
  for setting in keyboard keyboard-audio; do
    xcrun simctl spawn "$1" defaults write com.apple.preferences.sounds "$setting" -bool NO
  done
}

claim_simulator
# The extra simulators go back switched off, and so do the spare two (3 and 4, there for the overflow) when this run
# claimed one: an idle booted simulator still holds over a gigabyte.
finish() {
  local udid
  for udid in ${MORE_UDIDS[@]+"${MORE_UDIDS[@]}"}; do xcrun simctl shutdown "$udid" 2>/dev/null || true; done
  if [[ -n "$SIMULATOR_LOCK" && ( "$SIMULATOR" == "Atelier Test 3" || "$SIMULATOR" == "Atelier Test 4" ) ]]; then
    xcrun simctl shutdown "$SIMULATOR_UDID" 2>/dev/null || true
  fi
  release_simulator
}
trap finish EXIT

# Unit tests alone, or tests named on the command line: one simulator, one xcodebuild, as they always ran.
if [[ "$mode" == unit ]] || (( named )); then
  quiet_simulator "$SIMULATOR_UDID"
  scope=()
  [[ "$mode" == unit ]] && scope=(-only-testing:AtelierCoreTests)
  # Not exec: the simulator is freed once xcodebuild ends.
  xcodebuild test \
    -project Atelier.xcodeproj -scheme Atelier \
    -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" \
    -derivedDataPath build/DerivedData \
    -resultBundlePath "build/Results-iphone-$(date +%Y%m%d-%H%M%S).xcresult" \
    -skipPackagePluginValidation -skipMacroValidation \
    -parallel-testing-enabled NO \
    ${scope[@]+"${scope[@]}"} "$@"
  exit
fi

started=$SECONDS
# More simulators only while the Mac has the memory for them: one running the UI tests takes about 6 points of
# kern.memorystatus_level (24 GB), and below about 30 the Mac swaps and every simulator slows down, its timing-based
# tests first.
level=$(sysctl -n kern.memorystatus_level 2>/dev/null || echo 0)
room=$(( (level - ${ATELIER_TEST_MEMORY_FLOOR:-30}) / 8 ))
(( room < 0 )) && room=0
wanted=$(( ${ATELIER_TEST_SIMULATORS:-3} - 1 ))
(( room < wanted )) && { echo "Memory available: ${level}%: room for $room more simulator(s)" >&2; wanted=$room; }
claim_more_simulators "$wanted"
names=("$SIMULATOR" ${MORE_SIMULATORS[@]+"${MORE_SIMULATORS[@]}"})
udids=("$SIMULATOR_UDID" ${MORE_UDIDS[@]+"${MORE_UDIDS[@]}"})

# Each line: one simulator's tests, as -only-testing arguments.
shards=()
while IFS= read -r line; do [[ -n "$line" ]] && shards+=("$line"); done \
  < <(python3 -I scripts/ui_tests.py plan --simulators "${#udids[@]}" --mode "$mode")
(( ${#shards[@]} > 0 )) || { echo "No tests to run." >&2; exit 1; }
# Fewer shards than simulators (a small affected run): the ones left over go back at once.
while (( ${#udids[@]} > ${#shards[@]} )); do
  last=$(( ${#udids[@]} - 1 ))
  # The last one taken is the last of MORE_*: free it and forget it, so the exit trap never frees it again (by then
  # another run may hold it).
  more_last=$(( ${#MORE_LOCKS[@]} - 1 ))
  rm -rf "${MORE_LOCKS[$more_last]}"
  unset "MORE_LOCKS[$more_last]" "MORE_UDIDS[$more_last]" "MORE_SIMULATORS[$more_last]"
  unset "names[$last]" "udids[$last]"
done

for udid in "${udids[@]}"; do quiet_simulator "$udid" & done
wait

stamp=$(date +%Y%m%d-%H%M%S)
out="build/Shards-$stamp"
mkdir -p "$out"
echo "Building for testing (log: $out/build.log)…" >&2
if ! xcodebuild build-for-testing \
  -project Atelier.xcodeproj -scheme Atelier \
  -destination "platform=iOS Simulator,id=${udids[0]}" \
  -derivedDataPath build/DerivedData \
  -skipPackagePluginValidation -skipMacroValidation >"$out/build.log" 2>&1; then
  grep -E "error:|\*\* BUILD" "$out/build.log" | tail -20 >&2
  exit 1
fi
xctestrun=$(ls -t build/DerivedData/Build/Products/*.xctestrun | head -1)

# One line per finished test, with the simulator that ran it; the unit tests as one line.
for i in "${!shards[@]}"; do : >"$out/sim-$((i + 1)).log"; done
# /dev/null too: tail names each file only when it follows several, and the names say which simulator a line is from.
(tail -n +1 -F /dev/null "$out"/sim-*.log 2>/dev/null | awk '
  /^==> .* <==$/ { match($0, /sim-[0-9]+/); sim = substr($0, RSTART + 4, RLENGTH - 4); next }
  /Test [Cc]ase .-\[.*\]. (passed|failed)/ {
    name = $0; sub(/^.*-\[[A-Za-z0-9_]+\./, "", name); sub(/\].*$/, "", name); sub(/ /, "/", name)
    secs = $0; sub(/^.*\(/, "", secs); sub(/ seconds\).*$/, "", secs)
    printf "[%s] %s %s (%d s)\n", sim, ($0 ~ /passed/ ? "ok  " : "FAIL"), name, secs + 0.5; fflush()
  }
  /Test run with [0-9]+ tests? .*(passed|failed)/ { printf "[%s] unit: %s\n", sim, $0; fflush() }
  /Test [^ ]+\(.*\) failed after/ { printf "[%s] FAIL %s\n", sim, $0; fflush() }
') 2>/dev/null &
# Its stderr is dropped: stopped on purpose at the end, it would print a "Terminated" notice with the whole pipeline.
progress=$!
disown "$progress"

# The progress pipeline (tail never ends by itself) and the simulators' runs, on the way out.
stop_progress() { pkill -P "$progress" 2>/dev/null || true; kill "$progress" 2>/dev/null || true; }
pids=()
stop_shards() {
  local pid
  for pid in ${pids[@]+"${pids[@]}"}; do pkill -P "$pid" 2>/dev/null || true; kill "$pid" 2>/dev/null || true; done
  stop_progress
}
trap 'stop_shards; exit 130' INT TERM

for i in "${!shards[@]}"; do
  read -r -a selection <<<"${shards[$i]}"
  n=$((i + 1))
  echo "Simulator $n, \"${names[$i]}\": ${#selection[@]} items" >&2
  xcodebuild test-without-building \
    -xctestrun "$xctestrun" \
    -destination "platform=iOS Simulator,id=${udids[$i]}" \
    -derivedDataPath "$out/data-$n" \
    -resultBundlePath "$out/sim-$n.xcresult" \
    -parallel-testing-enabled NO \
    "${selection[@]}" "$@" >"$out/sim-$n.log" 2>&1 &
  pids+=($!)
done

failed=0
for i in "${!pids[@]}"; do
  if ! wait "${pids[$i]}"; then failed=1; echo "Simulator $((i + 1)) failed (log: $out/sim-$((i + 1)).log)" >&2; fi
done
sleep 1
stop_progress

result="build/Results-iphone-$stamp.xcresult"
bundles=()
for bundle in "$out"/sim-*.xcresult; do [[ -d "$bundle" ]] && bundles+=("$bundle"); done
if (( ${#bundles[@]} == 1 )); then
  cp -R "${bundles[0]}" "$result"
elif (( ${#bundles[@]} > 1 )); then
  xcrun xcresulttool merge "${bundles[@]}" --output-path "$result" >/dev/null
fi
if [[ -d "$result" ]]; then
  # The durations this run measured, so the next one shares its tests out better.
  python3 -I scripts/ui_tests.py learn "$result" || true
  python3 -I scripts/ui_tests.py summary "$result" || true
  echo "Result: $result" >&2
fi
echo "Wall clock: $(( (SECONDS - started) / 60 )) min $(( (SECONDS - started) % 60 )) s on ${#udids[@]} simulator(s)" >&2
exit "$failed"
