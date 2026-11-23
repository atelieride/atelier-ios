# Shared by scripts/live-e2e.sh and scripts/try-local.sh (sourced, not run): where the relay and Atelier checkouts
# are, the "Atelier Test" or "Atelier Test Duo" simulator, the local relay, and stopping what the scripts started.
# shellcheck shell=bash

IOS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SIMULATOR="Atelier Test"
SIMULATOR_TYPE="com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"
BUNDLE_ID="dev.useatelier.ios"
RELAY_PORT=8787

say() { printf '\033[1;35m▸\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m✗\033[0m %s\n' "$*" >&2; exit 1; }

# The relay checkout: RELAY_DIR, else next to this one.
find_relay() {
  RELAY_DIR="${RELAY_DIR:-$IOS_DIR/../atelier-relay}"
  [[ -f "$RELAY_DIR/wrangler.jsonc" ]] || fail "No relay checkout at $RELAY_DIR (set RELAY_DIR)."
  RELAY_DIR="$(cd "$RELAY_DIR" && pwd)"
  [[ -x "$RELAY_DIR/node_modules/.bin/wrangler" ]] || fail "The relay's dependencies are missing: run npm install in $RELAY_DIR."
}

# The Atelier checkout with iPhone access: ATELIER_DIR, else ../atelier, else its iphone-remote worktree (where the
# feature lives until it is merged).
find_atelier() {
  local candidate
  if [[ -n "${ATELIER_DIR:-}" ]]; then
    candidate="$ATELIER_DIR"
  else
    for candidate in "$IOS_DIR/../atelier" "$IOS_DIR/../atelier/.claude/worktrees/iphone-remote"; do
      [[ -f "$candidate/tests/e2e/iphone-live.manual.ts" ]] && break
    done
  fi
  [[ -f "$candidate/tests/e2e/iphone-live.manual.ts" ]] \
    || fail "No Atelier checkout with iPhone access found (looked at $candidate; set ATELIER_DIR)."
  ATELIER_DIR="$(cd "$candidate" && pwd)"
  [[ -d "$ATELIER_DIR/node_modules" ]] || fail "Atelier's dependencies are missing: run npm install in $ATELIER_DIR."
}

# --duo: "Atelier Test Duo", a folded iPhone Duo, instead of "Atelier Test". It must exist already: the scripts never
# create it.
use_duo() {
  SIMULATOR="Atelier Test Duo"
}

# The simulator's UDID; "Atelier Test" is created on first use. No other simulator is ever touched.
simulator_udid() {
  local udid
  # By the whole name and the parenthesis after it: "Atelier Test" is also a prefix of "Atelier Test Duo".
  udid=$(xcrun simctl list devices | awk -v name="    $SIMULATOR (" 'index($0, name) == 1 {
    if (match($0, /[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/)) print substr($0, RSTART, RLENGTH); exit }')
  if [[ -z "$udid" ]]; then
    [[ "$SIMULATOR" == "Atelier Test" ]] \
      || fail "No \"$SIMULATOR\" simulator: create it with the iPhone Duo device type first."
    local runtime
    runtime=$(xcrun simctl list runtimes | awk '/^iOS / && /com.apple.CoreSimulator.SimRuntime.iOS-[0-9-]*$/ {id=$NF} END {print id}')
    udid=$(xcrun simctl create "$SIMULATOR" "$SIMULATOR_TYPE" "$runtime")
  fi
  printf '%s\n' "$udid"
}

simulator_boot() {
  local udid="$1" setting
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
  # Never heard: a simulator plays its sounds through the Mac's speakers. Keyboard clicks go off before anything types.
  for setting in keyboard keyboard-audio; do
    xcrun simctl spawn "$udid" defaults write com.apple.preferences.sounds "$setting" -bool NO
  done
}

# Shows the simulator's screen: Simulator.app, or Device Hub, which took its place in Xcode 27.
simulator_show() {
  local udid="$1" developer app
  developer="$(xcode-select -p)"
  for app in "$developer/Applications/Simulator.app" "$developer/../Applications/DeviceHub.app"; do
    if [[ -d "$app" ]]; then
      open "$app" --args -CurrentDeviceUDID "$udid"
      return 0
    fi
  done
  say "Open Simulator (or Xcode's Device Hub) to see \"$SIMULATOR\"."
}

simulator_shutdown() {
  xcrun simctl shutdown "$1" 2>/dev/null || true
}

# Everything a process started, deepest first.
descendants() {
  local child
  for child in $(pgrep -P "$1" 2>/dev/null); do
    descendants "$child"
    echo "$child"
  done
}

# Stops these processes: SIGTERM, then SIGKILL for whatever is still there after $1 seconds.
stop_pids() {
  local left="$1" pid alive
  shift
  [[ $# -gt 0 ]] || return 0
  kill -TERM "$@" 2>/dev/null || true
  while (( left-- > 0 )); do
    alive=""
    for pid in "$@"; do kill -0 "$pid" 2>/dev/null && alive=1; done
    [[ -n "$alive" ]] || return 0
    sleep 1
  done
  kill -KILL "$@" 2>/dev/null || true
}

# A process and everything it started (all of them, not only the first: an app quitting slowly outlives its parent).
stop_tree() {
  local pid="$1" left="${2:-15}"
  # shellcheck disable=SC2046
  stop_pids "$left" $(descendants "$pid") "$pid"
}

# Waits up to $2 seconds for a process to end.
wait_gone() {
  local pid="$1" left="$2"
  while kill -0 "$pid" 2>/dev/null && (( left-- > 0 )); do sleep 1; done
  ! kill -0 "$pid" 2>/dev/null
}

# Starts the relay on $1 (127.0.0.1, or 0.0.0.0 for the local network), output to $2, with any further arguments for
# `wrangler dev`; sets RELAY_PID.
start_relay() {
  local ip="$1" log="$2" left=120
  shift 2
  if lsof -nP -iTCP:"$RELAY_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    fail "Port $RELAY_PORT is already in use: stop whatever listens there (a relay left running?) and try again."
  fi
  (cd "$RELAY_DIR" && exec node_modules/.bin/wrangler dev --ip "$ip" --port "$RELAY_PORT" "$@") >"$log" 2>&1 &
  RELAY_PID=$!
  until curl -fsS --max-time 2 "http://127.0.0.1:$RELAY_PORT/v1/health" >/dev/null 2>&1; do
    kill -0 "$RELAY_PID" 2>/dev/null || { tail -20 "$log" >&2; fail "The relay didn't start (log: $log)."; }
    (( left-- > 0 )) || { tail -20 "$log" >&2; fail "The relay didn't answer /v1/health within 2 minutes."; }
    sleep 1
  done
}

stop_relay() {
  [[ -n "${RELAY_PID:-}" ]] || return 0
  stop_tree "$RELAY_PID" 10
  RELAY_PID=""
}

# Stops the atelierd of an Atelier home and boots out its launchd jobs (atelierd's and its terminals'): only labels
# carrying that home's hash, so no other Atelier (the installed one, another dev instance) is touched.
stop_atelier_home() {
  local home="$1" pid hash label
  [[ -n "$home" && -d "$home" ]] || return 0
  pid=$(sed -n 's/.*"pid":[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$home/atelierd.json" 2>/dev/null | head -1)
  # The jobs first: launchd stops them, and won't start atelierd again.
  for hash in $(printf '%s' "$home" | shasum -a 256 | cut -c1-12) \
              $(printf '%s' "$(cd "$home" && pwd -P)" | shasum -a 256 | cut -c1-12); do
    for label in $(launchctl list | awk -v h="$hash" '$3 ~ "^dev\\.useatelier\\.(atelierd|session)\\." h "(\\.|$)" {print $3}'); do
      launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
    done
  done
  # Only a pid that still is an atelierd (daemon.js), never whatever got its number since.
  if [[ -n "$pid" ]] && ps -o command= -p "$pid" 2>/dev/null | grep -q 'daemon\.js'; then
    stop_pids 10 "$pid"
  fi
}
