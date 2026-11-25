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

# Atelier's repository, next to this one. The live scripts only fetch its origin there: its checked-out branch, its
# working tree, its worktrees and its branches are never touched, and nothing of the scripts is registered in it.
ATELIER_REPO="$IOS_DIR/../atelier"
# The scripts' own clone of it (`git clone --local`: its objects hardlinked, so quick and small), at Atelier's
# origin/main, detached, with node_modules of its own. Kept between runs as a cache: each run fetches and moves it to
# the new origin/main, and npm ci runs again only when package-lock.json or Node's version changed. Deleting the folder
# frees it all: nothing of it lives anywhere else.
LIVE_ATELIER="$IOS_DIR/.scratch/live-atelier"
# How long fetching Atelier's origin may take before the run goes on with what was fetched last.
ATELIER_FETCH_SECONDS=90

# The Atelier checkout the live scripts run: ATELIER_DIR when set (an Atelier branch not merged yet), else Atelier's
# current origin/main in LIVE_ATELIER; never the checkout next to this one as it is, on whatever branch. With `keep`
# (live-e2e.sh --no-build, which reuses what was built), LIVE_ATELIER stays on the commit it has.
find_atelier() {
  if [[ -z "${ATELIER_DIR:-}" ]]; then
    live_atelier "${1:-}"
    return
  fi
  [[ -f "$ATELIER_DIR/tests/e2e/iphone-live.manual.ts" ]] || fail "No Atelier checkout with iPhone access at $ATELIER_DIR."
  ATELIER_DIR="$(cd "$ATELIER_DIR" && pwd)"
  [[ -d "$ATELIER_DIR/node_modules" ]] || fail "Atelier's dependencies are missing: run npm install in $ATELIER_DIR."
  say "Atelier (ATELIER_DIR): $(git -C "$ATELIER_DIR" log -1 --format='%h %s' 2>/dev/null || echo "$ATELIER_DIR")"
}

# Runs a command, stopped with everything it started once it has taken $1 seconds: its status, or 124 then.
run_for_at_most() {
  local left="$1" pid
  shift
  "$@" &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if (( left-- <= 0 )); then
      stop_tree "$pid" 5
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 1
  done
  wait "$pid"
}

# The path $1 names with every link resolved, though its last parts may not exist yet: nothing is made to find it.
physical_path() {
  local path="$1" tail=""
  while [[ ! -e "$path" ]]; do
    tail="/$(basename "$path")$tail"
    path="$(dirname "$path")"
  done
  printf '%s%s\n' "$(cd "$path" && pwd -P)" "$tail"
}

# Whether $1 is the scripts' clone of the repository $2: the top of a repository of its own (its .git a folder, not a
# worktree's link), cloned from $2.
live_atelier_is_clone() {
  [[ -d "$1/.git" && ! -L "$1/.git" ]] || return 1
  [[ "$(git -C "$1" rev-parse --show-toplevel 2>/dev/null || true)" == "$1" ]] || return 1
  [[ "$(git -C "$1" config --get remote.origin.url 2>/dev/null || true)" == "$2" ]]
}

# Fetches Atelier's origin, brings LIVE_ATELIER to its origin/main (cloned again when missing or broken; left on its
# commit with `keep`), installs its dependencies when they changed, says which commit it runs, and sets ATELIER_DIR.
live_atelier() {
  local keep="$1" repo clone want installed log="$IOS_DIR/.scratch/live-atelier-npm.log"
  # No prompt can hold the run up: no terminal, no askpass dialog, ssh in batch mode.
  local quiet=(env GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=/usr/bin/false SSH_ASKPASS=/usr/bin/false
               "GIT_SSH_COMMAND=ssh -o BatchMode=yes")
  git -C "$ATELIER_REPO" rev-parse --git-dir >/dev/null 2>&1 \
    || fail "No Atelier repository at $ATELIER_REPO (or set ATELIER_DIR to an Atelier checkout)."
  repo="$(cd "$ATELIER_REPO" && pwd -P)"
  # Where the clone really is: a broken one is removed, so never a link, never the repository or a folder inside it.
  # Checked before anything is made there.
  [[ -L "$LIVE_ATELIER" ]] && fail "$LIVE_ATELIER is a symbolic link: remove it, the scripts keep their own clone there."
  clone="$(physical_path "$LIVE_ATELIER")"
  [[ "$clone" != "$repo" && "$clone" != "$repo/"* ]] \
    || fail "$LIVE_ATELIER resolves into Atelier's repository ($repo): the scripts keep their clone apart from it."
  mkdir -p "$(dirname "$clone")"

  say "Fetching Atelier's origin/main…"
  if ! run_for_at_most "$ATELIER_FETCH_SECONDS" "${quiet[@]}" git -C "$repo" fetch --quiet origin main; then
    say "Couldn't fetch Atelier's origin (offline, or it wants a sign-in): its origin/main as last fetched."
  fi
  git -C "$repo" rev-parse --verify --quiet 'refs/remotes/origin/main^{commit}' >/dev/null \
    || fail "Atelier's repository has no origin/main."

  # The clone's own `origin` is the repository next door, read locally: its origin/main lands in refs/live/main (the
  # clone's origin/* are that repository's own branches). Whatever changed in its tracked files goes: nobody works in
  # it. A clone that isn't one, or can't do that, is cloned again.
  if [[ -e "$clone" ]] && { ! live_atelier_is_clone "$clone" "$repo" \
       || ! git -C "$clone" fetch --quiet origin '+refs/remotes/origin/main:refs/live/main'; }; then
    say "Atelier's clone in $clone is broken: cloning it again."
    rm -rf "$clone"
  fi
  if [[ ! -e "$clone" ]]; then
    git clone --quiet --local --no-checkout "$repo" "$clone" \
      && git -C "$clone" fetch --quiet origin '+refs/remotes/origin/main:refs/live/main' \
      || fail "Couldn't clone Atelier into $clone."
  fi
  # A detached HEAD is a commit it checked out before: with `keep`, the one Atelier's last build came from.
  if [[ "$keep" == keep ]] && ! git -C "$clone" symbolic-ref -q HEAD >/dev/null; then
    say "Atelier: $(git -C "$clone" log -1 --format='%h %s'), kept for --no-build" \
        "(origin/main is $(git -C "$clone" rev-parse --short refs/live/main))"
  else
    git -C "$clone" checkout --quiet --force --detach refs/live/main || fail "Couldn't check out Atelier's origin/main."
    say "Atelier: origin/main, $(git -C "$clone" log -1 --format='%h %s')"
  fi
  [[ -f "$clone/tests/e2e/iphone-live.manual.ts" ]] || fail "That Atelier has no iPhone access."

  # The stamp lives in node_modules: one npm ci removed, or left half done, installs again.
  want="$(shasum -a 256 "$clone/package-lock.json" | cut -d' ' -f1) node $(node --version)"
  installed="$(cat "$clone/node_modules/.live-atelier-installed" 2>/dev/null || true)"
  if [[ "$want" != "$installed" ]]; then
    say "Installing Atelier's dependencies (npm ci, log: $log)…"
    # Electron fetches its binary on first use: here, rather than in the middle of a test.
    (cd "$clone" && npm ci && node -e 'require("electron")') >"$log" 2>&1 \
      || { tail -30 "$log" >&2; fail "Atelier's npm ci failed (log: $log)."; }
    printf '%s\n' "$want" >"$clone/node_modules/.live-atelier-installed"
  fi
  ATELIER_DIR="$clone"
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
