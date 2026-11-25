# Shared by scripts/live-e2e.sh and scripts/try-local.sh (sourced, not run): where the relay and Atelier checkouts
# are, the test simulator (claimed from scripts/simulators.sh), the local relay, and stopping what the scripts started.
# shellcheck shell=bash

IOS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/simulators.sh
source "$IOS_DIR/scripts/simulators.sh"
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

# Atelier's repository, next to this one. The live scripts only fetch its origin and keep a worktree of their own in
# it: its checked-out branch, its working tree, its other worktrees and its branches are never touched.
ATELIER_REPO="$IOS_DIR/../atelier"
# That worktree: Atelier's origin/main, detached, with node_modules of its own. Kept between runs as a cache: each run
# fetches, moves it to the new origin/main and runs npm ci again only when package-lock.json changed. To free the
# space: git -C ../atelier worktree remove --force <this checkout>/.scratch/live-atelier
LIVE_ATELIER="$IOS_DIR/.scratch/live-atelier"

# The Atelier checkout the live scripts run: ATELIER_DIR when set (an Atelier branch not merged yet), else Atelier's
# current origin/main in LIVE_ATELIER. Never the checkout next to this one as it is: whatever branch it is on.
find_atelier() {
  if [[ -z "${ATELIER_DIR:-}" ]]; then
    live_atelier
    return
  fi
  [[ -f "$ATELIER_DIR/tests/e2e/iphone-live.manual.ts" ]] || fail "No Atelier checkout with iPhone access at $ATELIER_DIR."
  ATELIER_DIR="$(cd "$ATELIER_DIR" && pwd)"
  [[ -d "$ATELIER_DIR/node_modules" ]] || fail "Atelier's dependencies are missing: run npm install in $ATELIER_DIR."
}

# Fetches Atelier's origin, brings LIVE_ATELIER to origin/main (made again when it is missing or broken), installs its
# dependencies when they changed, and sets ATELIER_DIR to it.
live_atelier() {
  local repo common top lock installed log="$IOS_DIR/.scratch/live-atelier-npm.log"
  git -C "$ATELIER_REPO" rev-parse --git-dir >/dev/null 2>&1 \
    || fail "No Atelier repository at $ATELIER_REPO (or set ATELIER_DIR to an Atelier checkout)."
  repo="$(cd "$ATELIER_REPO" && pwd)"
  common="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir)"
  say "Fetching Atelier's origin/main…"
  git -C "$repo" fetch --quiet origin main || say "Couldn't fetch: Atelier's origin/main as last fetched."
  git -C "$repo" rev-parse --verify --quiet 'origin/main^{commit}' >/dev/null || fail "Atelier's repository has no origin/main."

  # Ours only while it is the top of a worktree of that repository; anything else there (a folder left half made, a
  # worktree whose registration has gone, one that can't move to origin/main) is made again. Whatever changed in its
  # tracked files goes: nobody works in it.
  if [[ -e "$LIVE_ATELIER" ]]; then
    top="$(cd "$LIVE_ATELIER" && pwd -P)"
    if [[ "$(git -C "$LIVE_ATELIER" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)" != "$common" \
          || "$(git -C "$LIVE_ATELIER" rev-parse --show-toplevel 2>/dev/null || true)" != "$top" ]] \
       || ! git -C "$LIVE_ATELIER" checkout --quiet --force --detach origin/main; then
      say "Atelier's checkout in $LIVE_ATELIER is broken: making it again."
      rm -rf "$LIVE_ATELIER"
    fi
  fi
  if [[ ! -e "$LIVE_ATELIER" ]]; then
    mkdir -p "$(dirname "$LIVE_ATELIER")"
    # --force: the path may still be registered from a run whose folder has gone since.
    git -C "$repo" worktree add --quiet --force --detach "$LIVE_ATELIER" origin/main \
      || fail "Couldn't add Atelier's checkout at $LIVE_ATELIER."
  fi
  [[ -f "$LIVE_ATELIER/tests/e2e/iphone-live.manual.ts" ]] || fail "Atelier's origin/main has no iPhone access."

  # The stamp lives in node_modules: one npm ci removed, or left half done, installs again.
  lock="$(shasum -a 256 "$LIVE_ATELIER/package-lock.json" | cut -d' ' -f1)"
  installed="$(cat "$LIVE_ATELIER/node_modules/.live-atelier-lock" 2>/dev/null || true)"
  if [[ "$lock" != "$installed" ]]; then
    say "Installing Atelier's dependencies (npm ci, log: $log)…"
    # Electron fetches its binary on first use: here, rather than in the middle of a test.
    (cd "$LIVE_ATELIER" && npm ci && node -e 'require("electron")') >"$log" 2>&1 \
      || { tail -30 "$log" >&2; fail "Atelier's npm ci failed (log: $log)."; }
    printf '%s\n' "$lock" >"$LIVE_ATELIER/node_modules/.live-atelier-lock"
  fi
  ATELIER_DIR="$LIVE_ATELIER"
  say "Atelier's origin/main: $(git -C "$LIVE_ATELIER" log -1 --format='%h %s')"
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
