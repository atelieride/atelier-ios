#!/usr/bin/env bash
# The live end-to-end check: the real relay (wrangler dev on 127.0.0.1, without APNs credentials), a real Atelier
# (hidden, with a temporary home and atelierd of its own) and this app on a free test simulator (scripts/simulators.sh).
#   1. Atelier's side (its tests/e2e/iphone-live.manual.ts) opens a fresh project with workspaces and activities on: in
#      Workspace 1 a plain terminal and a session of the stand-in for Claude Code waiting for a permission, and an
#      activity, Release. It turns iPhone access on and shows a pairing code, which it hands over in handoff.json.
#   2. The app's side (AtelierUITests/AtelierLiveTests) types the code, Atelier chooses Allow, and the app turns
#      notifications on (it registers for pushes with Atelier). Then, each side checking its own screen and taking
#      turns through files: the app sees the workspace, the activity and the waiting row; allows the permission from
#      the row (Atelier sees the stand-in report it allowed); renames the session; opens it as a conversation (a reply
#      from its transcript; Atelier sees the phone's badge on its row), sends "Now build it" from the composer and sees
#      the prompt and Claude's reply (Atelier sees the prompt reach Claude, then makes it ask to run npm run build);
#      answers Yes on that permission's card (Atelier sees it allowed); opens the session's terminal from the ··· menu,
#      fitted, Fit to iPhone never tapped (Atelier sees the session keep its size throughout); starts a terminal in
#      Release (Atelier puts its row there); opens the plain terminal and types `echo from-iphone-live`; closes Release
#      from its head's swipe, its rows moved to Workspace 1.
#   3. With the app closed and "away from this Mac" forced, Atelier sees a session that starts waiting send a push,
#      the relay answer 503 NotConfigured, and the phone's registration kept: a second session's push goes out too.
# Silent: keyboard clicks off on the simulator, and no push reaches it (the relay has no APNs credentials, whatever
# its .dev.vars holds). Screenshots of both sides land in .scratch/live/iphone/ (git-ignored). Everything
# started here is stopped at the end, on failure and on Ctrl+C too; the app is removed and the simulator shut down.
#   scripts/live-e2e.sh              pair by typing the code
#   scripts/live-e2e.sh --link       pair by the QR code's link instead
#   scripts/live-e2e.sh --no-build   reuse the last builds (Atelier's out/, the app's build/DerivedData): Atelier's
#                                    clone stays on the commit it built, and the run says which
# The other checkouts: RELAY_DIR (default ../atelier-relay); Atelier is its current origin/main, in a clone of
# ../atelier the scripts keep in .scratch/live-atelier between runs (fetched each run, npm ci only when its
# package-lock.json or Node changed; deleting the folder frees it), unless ATELIER_DIR names another checkout (see
# scripts/live-common.sh). Of ../atelier only origin is fetched.
set -euo pipefail

source "$(dirname "$0")/live-common.sh"
cd "$IOS_DIR"

pair="code"
build=1
for arg in "$@"; do
  case "$arg" in
    --link) pair="link" ;;
    --no-build) build=0 ;;
    *) fail "Unknown option $arg (--link, --no-build)." ;;
  esac
done

find_relay
# Under --no-build, Atelier stays on the commit its out/ was built from: never a newer source with an older build.
if (( build )); then find_atelier; else find_atelier keep; fi
LIVE="$IOS_DIR/.scratch/live/iphone"
rm -rf "$LIVE"
mkdir -p "$LIVE"
# Not in a subshell: the claim is this script's, freed by its cleanup.
claim_simulator
UDID="$SIMULATOR_UDID"
RELAY_URL="http://127.0.0.1:$RELAY_PORT"
ATELIER_PID=""
IOS_BUILD_PID=""

finished=0
cleanup() {
  local status=$?
  # Bash 3.2 can report 0 after a `set -u` or `set -e` exit: only the last line says it all went through.
  (( finished )) || (( status )) || status=1
  trap - EXIT INT TERM
  set +e
  # Not bash's own "Terminated" line for each job stopped below.
  exec 2>/dev/null
  [[ -n "$IOS_BUILD_PID" ]] && stop_tree "$IOS_BUILD_PID" 10
  if [[ -n "$ATELIER_PID" ]] && kill -0 "$ATELIER_PID" 2>/dev/null; then
    # Interrupted: Playwright closes Atelier and runs its teardown on SIGINT; whatever is left goes after.
    kill -INT "$ATELIER_PID" 2>/dev/null
    wait_gone "$ATELIER_PID" 30 || stop_tree "$ATELIER_PID" 15
  fi
  if [[ -f "$LIVE/atelier.json" ]]; then
    stop_atelier_home "$(sed -n 's/.*"home":[[:space:]]*"\([^"]*\)".*/\1/p' "$LIVE/atelier.json")"
  fi
  stop_relay
  # The simulator remembers the app's notification permission: removed, the next run asks again.
  xcrun simctl uninstall "$UDID" "$BUNDLE_ID" 2>/dev/null
  simulator_shutdown "$UDID"
  release_simulator
  say "Stopped the relay, Atelier and the simulator."
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

say "Relay: $RELAY_DIR"
say "Atelier: $ATELIER_DIR"
say "Simulator: $SIMULATOR ($UDID)"

say "Starting the relay on ${RELAY_URL}…"
# No APNs credentials, even if .dev.vars has some: every push is answered 503 NotConfigured and none goes out.
start_relay 127.0.0.1 "$LIVE/relay.log" --var APNS_KEY_P8: --var APNS_KEY_ID: --var APNS_TEAM_ID:

if (( build )); then
  say "Building the app and Atelier (logs: $LIVE/*-build.log)…"
  xcodebuild build-for-testing -project Atelier.xcodeproj -scheme Atelier \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath build/DerivedData \
    -skipPackagePluginValidation -skipMacroValidation >"$LIVE/ios-build.log" 2>&1 &
  IOS_BUILD_PID=$!
  (cd "$ATELIER_DIR" && npm run build) >"$LIVE/atelier-build.log" 2>&1 \
    || { tail -30 "$LIVE/atelier-build.log" >&2; fail "Atelier's build failed."; }
  wait "$IOS_BUILD_PID" || { IOS_BUILD_PID=""; tail -30 "$LIVE/ios-build.log" >&2; fail "The app's build failed."; }
  IOS_BUILD_PID=""
fi

say "Booting the simulator with no app and no pairings…"
simulator_boot "$UDID"
xcrun simctl uninstall "$UDID" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl keychain "$UDID" reset

say "Starting Atelier's side (log: $LIVE/atelier.log)…"
(cd "$ATELIER_DIR" && ATELIER_LIVE_DIR="$LIVE" ATELIER_LIVE_RELAY="$RELAY_URL" ATELIER_E2E_SHOTS=1 \
  exec node_modules/.bin/playwright test --config playwright.manual.config.ts tests/e2e/iphone-live.manual.ts --reporter=line) \
  >"$LIVE/atelier.log" 2>&1 &
ATELIER_PID=$!
lock="$(cd "$ATELIER_DIR" && git rev-parse --git-common-dir)/atelier-e2e.lock"
[[ -f "$lock" ]] && say "Another e2e run holds Atelier's e2e lock: Atelier's side starts when it ends."
left=1800
until [[ -f "$LIVE/handoff.json" ]]; do
  kill -0 "$ATELIER_PID" 2>/dev/null || { tail -40 "$LIVE/atelier.log" >&2; fail "Atelier's side ended before showing a code."; }
  (( left-- > 0 )) || fail "Atelier's side showed no code within 30 minutes."
  sleep 1
done
say "Atelier shows a pairing code; the app pairs by $pair (log: $LIVE/phone.log)…"

phone=passed
TEST_RUNNER_ATELIER_LIVE_HANDOFF="$LIVE/handoff.json" TEST_RUNNER_ATELIER_LIVE_PAIR="$pair" \
  xcodebuild test-without-building -project Atelier.xcodeproj -scheme Atelier \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath build/DerivedData \
  -resultBundlePath "$LIVE/phone.xcresult" -parallel-testing-enabled NO \
  -only-testing:AtelierUITests/AtelierLiveTests >"$LIVE/phone.log" 2>&1 || phone=failed
# A skipped test passes too: it must have run.
summary=$(xcrun xcresulttool get test-results summary --path "$LIVE/phone.xcresult" 2>/dev/null || true)
if [[ "$phone" == passed ]] && ! python3 -I -c 'import json,sys; s=json.loads(sys.argv[1]); sys.exit(0 if s["passedTests"] == 1 and s["skippedTests"] == 0 else 1)' "$summary"; then
  phone=failed
fi
echo "$phone" >"$LIVE/phone-done"

# The phone's screenshots, by the names the test gave them.
if [[ -d "$LIVE/phone.xcresult" ]]; then
  xcrun xcresulttool export attachments --path "$LIVE/phone.xcresult" --output-path "$LIVE/phone-attachments" >/dev/null 2>&1 || true
  python3 -I - "$LIVE" <<'PY'
import json, os, shutil, sys
live = sys.argv[1]
raw = os.path.join(live, "phone-attachments")
try:
    manifest = json.load(open(os.path.join(raw, "manifest.json")))
except OSError:
    sys.exit(0)
for test in manifest:
    for attachment in test.get("attachments", []):
        name = attachment.get("suggestedHumanReadableName", "").split("_")[0]
        if name.startswith("phone-"):
            shutil.copy(os.path.join(raw, attachment["exportedFileName"]), os.path.join(live, name + ".png"))
PY
fi

say "Waiting for Atelier's side to finish…"
atelier=passed
wait_gone "$ATELIER_PID" 300 || fail "Atelier's side didn't finish within 5 minutes of the phone's."
wait "$ATELIER_PID" || atelier=failed
ATELIER_PID=""

echo
say "Phone: $phone · Atelier: $atelier"
ls "$LIVE"/*.png 2>/dev/null | sed 's/^/  /'
if [[ -f "$LIVE/push.json" ]]; then
  python3 -I -c 'import json,sys; p=json.load(open(sys.argv[1])); print("  Push: %d sent, each answered %s; registration kept: %s" % (p["pushes"], p["answered"], p["keptAfter503"]))' "$LIVE/push.json"
fi
if [[ "$phone" != passed ]]; then
  grep -E "error:|Failing tests|failed -" "$LIVE/phone.log" | head -20 >&2 || true
fi
if [[ "$atelier" != passed ]]; then
  tail -40 "$LIVE/atelier.log" >&2
fi
[[ "$phone" == passed && "$atelier" == passed ]] || fail "The live check failed (logs in $LIVE)."
say "The live check passed."
finished=1
