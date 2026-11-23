#!/usr/bin/env bash
# Try iPhone access by hand, all on this Mac: the relay, a fresh Atelier on a fresh project, and this app on the
# "Atelier Test" simulator. Nothing of yours is used: Atelier runs from source with a temporary home of its own
# (settings, atelierd, sessions), iPhone access already on and pointed at the local relay, workspaces and activities
# on (so the phone shows the sidebar's grouping), and the test stand-in for Claude Code (unless --real-claude), so a
# Claude session started from the phone never runs on your account. The relay has no APNs credentials unless its
# .dev.vars gives some, and even then it can't reach APNs locally: no notification reaches the phone. Ctrl+C (or
# quitting that Atelier) stops everything this started and removes its temporary folders.
#   scripts/try-local.sh             the relay on 127.0.0.1: this Mac and the Simulator
#   scripts/try-local.sh --duo       the "Atelier Test Duo" simulator (a folded iPhone Duo; it must exist) instead
#   scripts/try-local.sh --lan       the relay on every interface, for an iPhone on the same Wi-Fi running a Debug
#                                    build (macOS may ask whether to accept incoming connections); Atelier's QR code
#                                    then names the Mac's address on the local network
#   scripts/try-local.sh --no-build  install the app as last built
#   scripts/try-local.sh --real-claude
#                                    Claude sessions run your real Claude Code (the one on PATH, your default
#                                    account) instead of the stand-in: on your account, in the throwaway project
#   scripts/try-local.sh --hidden    everything as above, but nothing on screen (Atelier's window stays hidden, the
#                                    simulator isn't shown): to check this script itself
# The other checkouts: RELAY_DIR (default ../atelier-relay) and ATELIER_DIR (see scripts/live-common.sh).
set -euo pipefail

source "$(dirname "$0")/live-common.sh"
cd "$IOS_DIR"

lan=0
build=1
hidden=0
claude_bin=""
for arg in "$@"; do
  case "$arg" in
    --lan) lan=1 ;;
    --duo) use_duo ;;
    --hidden) hidden=1 ;;
    --no-build) build=0 ;;
    --real-claude)
      # Installed by Claude Code's installer in ~/.local/bin, or anywhere else on PATH.
      claude_bin=$(PATH="$PATH:$HOME/.local/bin" command -v claude || true)
      [[ -n "$claude_bin" ]] || fail "No claude on PATH or in ~/.local/bin."
      ;;
    *) fail "Unknown option $arg (--lan, --duo, --no-build, --real-claude, --hidden)." ;;
  esac
done

find_relay
find_atelier
UDID=$(simulator_udid)

if (( lan )); then
  iface=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}')
  ip=$(ipconfig getifaddr "${iface:-en0}" 2>/dev/null || true)
  [[ -n "$ip" ]] || fail "No local network address found (is this Mac on Wi-Fi or Ethernet?)."
  # Atelier and Debug builds of the app take http only to a private address (a VPN's isn't one).
  [[ "$ip" =~ ^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.) ]] \
    || fail "The default route's address $ip isn't a private one (a VPN?): connect to the Wi-Fi without it."
  RELAY_URL="http://$ip:$RELAY_PORT"
  bind=0.0.0.0
else
  RELAY_URL="http://127.0.0.1:$RELAY_PORT"
  bind=127.0.0.1
fi

tmp="${TMPDIR:-/tmp}"
TRY=$(mktemp -d "${tmp%/}/atelier-try.XXXXXX")
PROJECT="$TRY/iphone-demo"
mkdir -p "$PROJECT"
printf '# iphone-demo\n\nA throwaway project for trying iPhone access. It is removed when try-local.sh stops.\n' >"$PROJECT/README.md"
ATELIER_PID=""
HOME_FILE="$TRY/atelier-home"

cleanup() {
  trap - EXIT INT TERM
  set +e
  echo
  say "Stopping…"
  # Not bash's own "Terminated" line for each job stopped below.
  exec 2>/dev/null
  [[ -n "$ATELIER_PID" ]] && stop_tree "$ATELIER_PID" 15
  # And the app itself if it outlived the tool that started it: found by this run's own project folder.
  # shellcheck disable=SC2046
  stop_pids 15 $(pgrep -f -- "--project=$PROJECT" 2>/dev/null)
  [[ -f "$HOME_FILE" ]] && stop_atelier_home "$(cat "$HOME_FILE")"
  stop_relay
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null
  simulator_shutdown "$UDID"
  rm -rf "$TRY"
  say "Stopped the relay, Atelier and the simulator; removed $TRY."
}
trap cleanup EXIT
trap 'exit 130' INT TERM

say "Starting the relay on $RELAY_URL (log: $TRY/relay.log)…"
start_relay "$bind" "$TRY/relay.log"

app="build/DerivedData/Build/Products/Debug-iphonesimulator/Atelier.app"
if (( build )) || [[ ! -d "$app" ]]; then
  say "Building the app (log: $TRY/ios-build.log)…"
  xcodebuild build -project Atelier.xcodeproj -scheme Atelier -configuration Debug \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath build/DerivedData \
    -skipPackagePluginValidation -skipMacroValidation >"$TRY/ios-build.log" 2>&1 \
    || { tail -30 "$TRY/ios-build.log" >&2; fail "The app's build failed."; }
fi

say "Installing it on \"$SIMULATOR\", with no earlier pairings…"
simulator_boot "$UDID"
xcrun simctl uninstall "$UDID" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl keychain "$UDID" reset
xcrun simctl install "$UDID" "$app"
(( hidden )) || simulator_show "$UDID"
xcrun simctl launch "$UDID" "$BUNDLE_ID" >/dev/null

say "Starting Atelier from $ATELIER_DIR (log: $TRY/atelier.log)…"
# The e2e environment (tests/e2e/env.ts: temporary home, empty zsh config, guards for claude, gh and ssh, no Keychain,
# test URLs for every service), minus what hides the window (unless --hidden) and keeps copies off the clipboard; then
# that home's preferences before the first launch: iPhone access on with the local relay, workspaces in every project
# and activities inside them.
(cd "$ATELIER_DIR" && TMPDIR="$TRY" TRY_RELAY="$RELAY_URL" TRY_PROJECT="$PROJECT" TRY_HOME_FILE="$HOME_FILE" \
  TRY_CLAUDE="$claude_bin" TRY_HIDDEN="$hidden" \
  exec node --experimental-strip-types --no-warnings --input-type=module -e '
    import { spawn } from "node:child_process";
    import { writeFileSync } from "node:fs";
    import { join, resolve } from "node:path";
    const { e2eEnv } = await import("./tests/e2e/env.ts");
    const { env, home } = e2eEnv({ ATELIER_CLAUDE_BIN: process.env.TRY_CLAUDE || resolve("tests/e2e/fake-claude.pl") });
    if (process.env.TRY_HIDDEN !== "1") delete env.ATELIER_TEST_BACKGROUND;
    delete env.ATELIER_TEST_CLIPBOARD_LOG;
    const prefs = { remoteAccess: true, remoteRelay: process.env.TRY_RELAY, workspacesEverywhere: true, wsActivities: true };
    writeFileSync(join(home, "preferences.json"), JSON.stringify(prefs), { mode: 0o600 });
    writeFileSync(process.env.TRY_HOME_FILE, home);
    const child = spawn("node_modules/.bin/electron-vite", ["dev", "--", `--project=${process.env.TRY_PROJECT}`], { env, stdio: "inherit" });
    child.on("exit", (code) => process.exit(code ?? 1));
  ') >"$TRY/atelier.log" 2>&1 &
ATELIER_PID=$!

cat <<EOF

$(printf '\033[1m')Ready.$(printf '\033[0m') Atelier opens on the project "iphone-demo" (workspaces on); the "$SIMULATOR" simulator runs the app.
  1. In Atelier, click Pair iPhone… (Settings › iPhone, or the command palette): it shows a code and a QR code.
  2. On the "$SIMULATOR" simulator, tap Enter code and type that code.
  3. In Atelier, click Allow.
  4. On the phone, tap + next to Workspace 1, start a session or a terminal: Atelier shows it there too. An activity
     made in Atelier (the workspace's +, New Activity…) shows up on the phone with its own +.
EOF
if (( lan )); then
  printf '  On an iPhone on this Wi-Fi (a Debug build): scan the QR code, or type the code with Relay set to %s.\n' "$RELAY_URL"
fi
if [[ -n "$claude_bin" ]]; then
  printf '  Claude sessions run your real Claude Code (%s), on your default account.\n' "$claude_bin"
fi
printf '\nCtrl+C stops everything.\n'

# Until Ctrl+C, or until that Atelier quits.
wait "$ATELIER_PID" || true
ATELIER_PID=""
say "Atelier quit."
