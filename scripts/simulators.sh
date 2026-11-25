# The test simulators every checkout and worktree of this repository shares (sourced, not run): two iPhone 17 Pros,
# "Atelier Test" and "Atelier Test 2", created on first use, so two runs can go at once. A script claims a free one
# (a lock in the git common dir, which every worktree shares) and frees it when it ends; with both busy it waits. No
# other simulator is ever touched.
# shellcheck shell=bash

SIMULATOR_NAMES=("Atelier Test" "Atelier Test 2")
SIMULATOR_TYPE="com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"
SIMULATOR_LOCKS="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --path-format=absolute --git-common-dir)/simulators"
SIMULATOR=""
SIMULATOR_UDID=""
SIMULATOR_LOCK=""

# A simulator's UDID by its whole name and the parenthesis after it ("Atelier Test" is a prefix of "Atelier Test 2");
# empty when it doesn't exist.
simulator_udid_of() {
  xcrun simctl list devices | awk -v name="    $1 (" 'index($0, name) == 1 {
    if (match($0, /[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/)) print substr($0, RSTART, RLENGTH); exit }'
}

# The simulator's UDID, created on the newest iOS runtime when it doesn't exist yet.
simulator_ensure() {
  local udid runtime
  udid=$(simulator_udid_of "$1")
  if [[ -z "$udid" ]]; then
    runtime=$(xcrun simctl list runtimes | awk '/^iOS / && /com.apple.CoreSimulator.SimRuntime.iOS-[0-9-]*$/ {id=$NF} END {print id}')
    # Braced: in a UTF-8 locale bash reads the bytes of "…" as part of an unbraced name.
    echo "Creating the \"$1\" simulator on ${runtime}…" >&2
    udid=$(xcrun simctl create "$1" "$SIMULATOR_TYPE" "$runtime")
  fi
  printf '%s\n' "$udid"
}

# A test run on the simulator that took no lock (a checkout whose scripts predate the locks): xcodebuild naming it.
simulator_in_use() {
  local pid
  for pid in $(pgrep -x xcodebuild || true); do
    ps -o args= -p "$pid" 2>/dev/null | grep -q "id=$1" && return 0
  done
  return 1
}

# Claims a free simulator for this script: sets SIMULATOR and SIMULATOR_UDID. The script frees it with
# release_simulator when it ends (its own EXIT trap). A script started by one that holds a simulator (push-check runs
# test.sh) gets that one through ATELIER_SIMULATOR and frees nothing.
claim_simulator() {
  if [[ -n "${ATELIER_SIMULATOR:-}" ]]; then
    SIMULATOR="$ATELIER_SIMULATOR"
    SIMULATOR_UDID=$(simulator_ensure "$SIMULATOR")
    return
  fi
  mkdir -p "$SIMULATOR_LOCKS"
  local name lock holder said=0
  while true; do
    for name in "${SIMULATOR_NAMES[@]}"; do
      lock="$SIMULATOR_LOCKS/$name.lock"
      # A lock whose script is gone (killed before it could free it) frees the simulator.
      holder=$(cat "$lock/pid" 2>/dev/null || true)
      if [[ -d "$lock" && -n "$holder" ]] && ! kill -0 "$holder" 2>/dev/null; then rm -rf "$lock"; fi
      mkdir "$lock" 2>/dev/null || continue
      echo $$ >"$lock/pid"
      SIMULATOR_UDID=$(simulator_ensure "$name")
      if simulator_in_use "$SIMULATOR_UDID"; then
        rm -rf "$lock"
        continue
      fi
      SIMULATOR="$name"
      SIMULATOR_LOCK="$lock"
      export ATELIER_SIMULATOR="$name"
      echo "Simulator: \"$SIMULATOR\" ($SIMULATOR_UDID)" >&2
      return
    done
    (( said )) || echo "Both test simulators are busy: waiting for one to free up…" >&2
    said=1
    sleep 10
  done
}

# Frees the simulator this script claimed (nothing when it was handed one).
release_simulator() {
  [[ -n "$SIMULATOR_LOCK" ]] && rm -rf "$SIMULATOR_LOCK"
  SIMULATOR_LOCK=""
}
