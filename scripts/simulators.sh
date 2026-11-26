# The test simulators every checkout and worktree of this repository shares (sourced, not run): four iPhone 17 Pros,
# "Atelier Test" … "Atelier Test 4", created on first use. A script claims a free one (a lock in the git common dir,
# which every worktree shares) and frees it when it ends; with all of them busy it waits. scripts/test.sh then takes
# up to two more that are free at that moment, to share its tests out (claim_more_simulators). No other simulator is
# ever touched. Branches whose script knows only the first two still take those through the same locks.
# shellcheck shell=bash

SIMULATOR_NAMES=("Atelier Test" "Atelier Test 2" "Atelier Test 3" "Atelier Test 4")
SIMULATOR_TYPE="com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"
SIMULATOR_LOCKS="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --path-format=absolute --git-common-dir)/simulators"
SIMULATOR=""
SIMULATOR_UDID=""
SIMULATOR_LOCK=""
# The simulators claim_more_simulators took besides SIMULATOR, freed with it.
MORE_SIMULATORS=()
MORE_UDIDS=()
MORE_LOCKS=()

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
  local name said=0
  while true; do
    for name in "${SIMULATOR_NAMES[@]}"; do
      lock_simulator "$name" || continue
      SIMULATOR="$name"
      SIMULATOR_UDID="$LOCKED_UDID"
      SIMULATOR_LOCK="$LOCKED_LOCK"
      export ATELIER_SIMULATOR="$name"
      echo "Simulator: \"$SIMULATOR\" ($SIMULATOR_UDID)" >&2
      return
    done
    (( said )) || echo "Every test simulator is busy: waiting for one to free up…" >&2
    said=1
    sleep 10
  done
}

# Takes the simulator `name` if it is free: sets LOCKED_UDID and LOCKED_LOCK and succeeds, or fails at once.
lock_simulator() {
  local name="$1" lock holder
  mkdir -p "$SIMULATOR_LOCKS"
  lock="$SIMULATOR_LOCKS/$name.lock"
  # A lock whose script is gone (killed before it could free it) frees the simulator.
  holder=$(cat "$lock/pid" 2>/dev/null || true)
  if [[ -d "$lock" && -n "$holder" ]] && ! kill -0 "$holder" 2>/dev/null; then rm -rf "$lock"; fi
  mkdir "$lock" 2>/dev/null || return 1
  echo $$ >"$lock/pid"
  LOCKED_UDID=$(simulator_ensure "$name")
  if simulator_in_use "$LOCKED_UDID"; then
    rm -rf "$lock"
    return 1
  fi
  LOCKED_LOCK="$lock"
}

# After claim_simulator: takes up to `count` more simulators that are free right now (never waits for them) into
# MORE_SIMULATORS and MORE_UDIDS; release_simulator frees them too. A script handed its simulator takes none.
claim_more_simulators() {
  local count="$1" name
  [[ -n "$SIMULATOR_LOCK" ]] || return 0
  for name in "${SIMULATOR_NAMES[@]}"; do
    (( ${#MORE_SIMULATORS[@]} < count )) || break
    [[ "$name" == "$SIMULATOR" ]] && continue
    lock_simulator "$name" || continue
    MORE_SIMULATORS+=("$name")
    MORE_UDIDS+=("$LOCKED_UDID")
    MORE_LOCKS+=("$LOCKED_LOCK")
    echo "Also simulator: \"$name\" ($LOCKED_UDID)" >&2
  done
}

# Frees the simulators this script claimed (nothing when it was handed one).
release_simulator() {
  [[ -n "$SIMULATOR_LOCK" ]] && rm -rf "$SIMULATOR_LOCK"
  SIMULATOR_LOCK=""
  local lock
  for lock in ${MORE_LOCKS[@]+"${MORE_LOCKS[@]}"}; do rm -rf "$lock"; done
  MORE_SIMULATORS=()
  MORE_UDIDS=()
  MORE_LOCKS=()
}
