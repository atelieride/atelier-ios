#!/usr/bin/env bash
# Checks push notifications on a simulator from end to end: the app (fake host, a known push key) turns
# notifications on and goes to the background; then this script sends a silent `simctl push`, sealed for it, about
# "Refactor the sidebar". The notification service extension must open it (the banner shows the notice, not the
# relay's generic text) and a tap must open that session (PushCheckTests).
#   scripts/push-check.sh [--duo]
# Quiet: the payload has no sound (a simulator plays it through the Mac's speakers), and a push goes only once the
# test is waiting for it: at most three, 20 s apart, none after the banner shows. The test and this script meet
# through marker files (`ready`, `done`) in a temporary folder. The simulator remembers the notification permission
# it gave: the app is uninstalled at the end so the next UI test run asks again.
set -euo pipefail

cd "$(dirname "$0")/.."

SIMULATOR="Atelier Test"
args=()
if [[ "${1:-}" == "--duo" ]]; then
  SIMULATOR="Atelier Test Duo"
  args=(--duo)
fi
udid=$(xcrun simctl list devices | grep "    $SIMULATOR (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
[[ -n "$udid" ]] || { echo "error: no \"$SIMULATOR\" simulator" >&2; exit 1; }

key="AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
notice='{"v":1,"kind":"waiting","title":"Refactor the sidebar","subtitle":"aurora-web","body":"Needs permission · Bash npm test","project":"p-aurora","id":"s-refactor","at":1795400000000}'
markers=$(mktemp -d "${TMPDIR:-/tmp}/atelier-push.XXXXXX")
payload="$markers/payload.json"
swift scripts/seal-push.swift "$key" "$notice" > "$payload"
if grep -q '"sound"' "$payload"; then
  echo "error: the test payload must be silent" >&2
  exit 1
fi

TEST_RUNNER_PUSH_CHECK="$markers" scripts/test.sh ${args[@]+"${args[@]}"} ui \
  -only-testing:AtelierUITests/PushCheckTests/testAPushArrivesAndATapOpensTheSession &
test_pid=$!
cleanup() {
  kill "$test_pid" 2>/dev/null || true
  rm -rf "$markers"
}
trap cleanup EXIT INT TERM

# The test says when it waits for the banner, and when it has seen it.
while kill -0 "$test_pid" 2>/dev/null && [[ ! -e "$markers/ready" ]]; do sleep 1; done
sent=0
while kill -0 "$test_pid" 2>/dev/null && [[ ! -e "$markers/done" ]] && (( sent < 3 )); do
  xcrun simctl push "$udid" dev.useatelier.ios "$payload" >/dev/null
  sent=$((sent + 1))
  echo "push-check: sent push $sent"
  for _ in $(seq 20); do
    if [[ -e "$markers/done" ]] || ! kill -0 "$test_pid" 2>/dev/null; then break; fi
    sleep 1
  done
done
status=0
wait "$test_pid" || status=$?
xcrun simctl uninstall "$udid" dev.useatelier.ios || true
exit $status
