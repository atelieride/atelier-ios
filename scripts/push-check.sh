#!/usr/bin/env bash
# Checks push notifications on a simulator from end to end: the app (fake host, a known push key) turns
# notifications on and goes to the background; then this script sends a silent `simctl push`, sealed for it, about
# "Refactor the sidebar". The notification service extension must open it (the banner shows the notice, not the
# relay's generic text) and a tap must open that session (PushCheckTests).
#   scripts/push-check.sh            a tap on the banner opens the session
#   scripts/push-check.sh --answer   the notice carries its request's wait: the banner, pressed, offers Allow and
#                                    Deny, and Allow opens the session under that request's confirmation
# `simctl push` skips the notification service extension, so for --answer the payload names the category the
# extension would set (`aps.category`), as a delivered notice gets it on a device.
# Quiet: the payload has no sound (a simulator plays it through the Mac's speakers), and a push goes only once the
# test is waiting for it: at most three, 20 s apart, none after the banner shows. The test and this script meet
# through marker files (`ready`, `done`) in a temporary folder. The simulator remembers the notification permission
# it gave: the app is uninstalled at the end so the next UI test run asks again.
set -euo pipefail

cd "$(dirname "$0")/.."

answer=0
case "${1:-}" in
  "") ;;
  --answer) answer=1 ;;
  *) echo "usage: scripts/push-check.sh [--answer]" >&2; exit 64 ;;
esac

# shellcheck source=scripts/simulators.sh
source scripts/simulators.sh
# The push goes to the simulator the test runs on: this script claims it, and test.sh is handed it.
claim_simulator
trap release_simulator EXIT
udid="$SIMULATOR_UDID"

key="AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
notice='{"v":1,"kind":"waiting","title":"Refactor the sidebar","subtitle":"aurora-web","body":"Needs permission · Bash npm test","project":"p-aurora","id":"s-refactor","at":1795400000000}'
test_name=testAPushArrivesAndATapOpensTheSession
if (( answer )); then
  notice='{"v":1,"kind":"waiting","title":"Refactor the sidebar","subtitle":"aurora-web","body":"Needs permission · Bash npm test","project":"p-aurora","id":"s-refactor","at":1795400000000,"wait":"w-refactor-1"}'
  test_name=testAllowOnAPushOpensItsConfirmation
fi
markers=$(mktemp -d "${TMPDIR:-/tmp}/atelier-push.XXXXXX")
payload="$markers/payload.json"
swift scripts/seal-push.swift "$key" "$notice" > "$payload"
if (( answer )); then
  # What the notification service extension sets on a notice with a wait (PushInbox.answerCategory).
  python3 -I - "$payload" <<'PY'
import json, sys
path = sys.argv[1]
payload = json.load(open(path))
payload["aps"]["category"] = "answer"
json.dump(payload, open(path, "w"), sort_keys=True)
PY
fi
if grep -q '"sound"' "$payload"; then
  echo "error: the test payload must be silent" >&2
  exit 1
fi

TEST_RUNNER_PUSH_CHECK="$markers" scripts/test.sh ui \
  -only-testing:"AtelierUITests/PushCheckTests/$test_name" &
test_pid=$!
cleanup() {
  kill "$test_pid" 2>/dev/null || true
  rm -rf "$markers"
  release_simulator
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
