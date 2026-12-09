#!/usr/bin/env bash
# Try iPhone access by hand, all on this Mac: the relay, a fresh Atelier on a fresh project, and this app on a free
# test simulator (scripts/simulators.sh), held until the script stops. Atelier runs from source with a temporary home of its own (settings, atelierd, sessions),
# iPhone access already on and pointed at the local relay, and workspaces and activities on (so the phone shows the
# sidebar's grouping). Claude sessions run your real Claude Code (the one on PATH or in ~/.local/bin) on your default
# account, in the throwaway project: one starts only when you start it, so nothing runs on your account until then.
# Atelier then reads Claude's history where that claude writes it (~/.claude/projects), so the phone follows the
# conversation and voice mode hears Claude's replies; with the stand-in it reads none.
# The project is deleted at the end; a conversation had there stays in Claude's history. --fake-claude runs the test
# stand-in for Claude Code instead (also when no claude is found). The relay has no APNs credentials unless its
# .dev.vars gives some, and even then it can't reach APNs locally: no notification reaches the phone. Ctrl+C (or
# quitting that Atelier) stops everything this started and removes its temporary folders.
#   scripts/try-local.sh             the relay on 127.0.0.1: this Mac and the Simulator
#   scripts/try-local.sh --lan       the relay on every interface, for an iPhone on the same Wi-Fi running a Debug
#                                    build (macOS may ask whether to accept incoming connections); Atelier's QR code
#                                    then names the Mac's address on the local network
#   scripts/try-local.sh --device <UDID or name>
#                                    your own iPhone instead of a simulator (implies --lan): builds the Debug app for
#                                    it, signed for the team in Config/Local.xcconfig, installs and opens it. The
#                                    first build registers the app, its App Group and the iPhone on that team's Apple
#                                    Developer account. The iPhone needs Developer Mode, and the cable or this Wi-Fi.
#                                    Ctrl+C leaves the app on the phone
#   scripts/try-local.sh --device <UDID or name> --relay https://relay.useatelier.dev
#                                    a relay already online instead of starting one here: the iPhone can then be on
#                                    any network (try it with Wi-Fi off). Only https; nothing local is listening
#   scripts/try-local.sh --no-build  install the app as last built
#   scripts/try-local.sh --fake-claude
#                                    Claude sessions run the test stand-in for Claude Code instead of yours: nothing
#                                    on your account (--real-claude, the default, is still accepted)
#   scripts/try-local.sh --hidden    everything as above, but nothing on screen (Atelier's window stays hidden, the
#                                    simulator isn't shown): to check this script itself
# The other checkouts: RELAY_DIR (default ../atelier-relay); Atelier is its current origin/main, in a clone of
# ../atelier the scripts keep in .scratch/live-atelier between runs (fetched each run, npm ci only when its
# package-lock.json or Node changed; deleting the folder frees it), unless ATELIER_DIR names another checkout (see
# scripts/live-common.sh). Of ../atelier only origin is fetched.
set -euo pipefail

source "$(dirname "$0")/live-common.sh"
cd "$IOS_DIR"

lan=0
build=1
hidden=0
fake_claude=0
device=""
remote_relay=""
while (( $# )); do
  case "$1" in
    --relay)
      [[ $# -ge 2 && "$2" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?/?$ ]] \
        || fail "--relay needs an online relay's https address, such as https://relay.useatelier.dev."
      remote_relay="${2%/}"
      shift
      ;;
    --lan) lan=1 ;;
    --hidden) hidden=1 ;;
    --no-build) build=0 ;;
    --device)
      [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || fail "--device needs the iPhone's UDID or name (as Xcode › Devices shows it)."
      device="$2"
      lan=1
      shift
      ;;
    --fake-claude) fake_claude=1 ;;
    # The default now: kept so older notes and habits still work.
    --real-claude) ;;
    *) fail "Unknown option $1 (--lan, --device <UDID or name>, --relay <https URL>, --no-build, --fake-claude, --hidden)." ;;
  esac
  shift
done
# An online relay needs no address on this network: --device's --lan doesn't apply.
[[ -z "$remote_relay" ]] || lan=0

# Your Claude Code, installed by its installer in ~/.local/bin or anywhere else on PATH; the stand-in when asked, or
# when there is none.
claude_bin=""
if (( ! fake_claude )); then
  claude_bin=$(PATH="$PATH:$HOME/.local/bin" command -v claude || true)
  [[ -n "$claude_bin" ]] || say "No claude on PATH or in ~/.local/bin: Claude sessions run the test stand-in."
fi

if [[ -n "$device" ]]; then
  # The signing team: Config/Local.xcconfig (git-ignored), never the example's placeholder.
  # `|| true`: without the file, sed fails and pipefail would end the script before the message below.
  team=$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*\([A-Z0-9]\{10\}\).*/\1/p' \
    Config/Local.xcconfig 2>/dev/null | tail -1 || true)
  [[ -n "$team" && "$team" != ABCDE12345 ]] \
    || fail "No signing team: copy Config/Local.xcconfig.example to Config/Local.xcconfig and set DEVELOPMENT_TEAM."
  # xcodebuild finds a device by its UDID (00008110-001A2B3C4D5E801E, or 40 hex digits on older iPhones) or its
  # name; devicectl takes either as it is.
  if [[ "$device" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$ || "$device" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    destination="platform=iOS,id=$device"
  else
    destination="platform=iOS,name=$device"
  fi
fi

[[ -n "$remote_relay" ]] || find_relay
find_atelier
# No simulator at all for a device.
UDID=""
if [[ -z "$device" ]]; then
  # Not in a subshell: the claim is this script's, freed by its cleanup.
  claim_simulator
  UDID="$SIMULATOR_UDID"
fi

if [[ -n "$remote_relay" ]]; then
  RELAY_URL="$remote_relay"
  curl -fsS --max-time 10 "$RELAY_URL/v1/health" >/dev/null 2>&1 || fail "The relay at $RELAY_URL doesn't answer its health check."
elif (( lan )); then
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
  rm -rf "$TRY"
  if [[ -n "$UDID" ]]; then
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null
    simulator_shutdown "$UDID"
    release_simulator
    say "Stopped ${remote_relay:+Atelier and the simulator (the online relay stays)}${remote_relay:-the relay, Atelier and the simulator}; removed $TRY."
  else
    say "Stopped ${remote_relay:+Atelier (the online relay stays)}${remote_relay:-the relay and Atelier}; removed $TRY."
    say "The app stays on \"$device\". To remove it: touch and hold Atelier Local on the Home Screen, then Remove App › Delete App."
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

if [[ -n "$remote_relay" ]]; then
  say "Using the online relay at $RELAY_URL."
else
  say "Starting the relay on $RELAY_URL (log: $TRY/relay.log)…"
  start_relay "$bind" "$TRY/relay.log"
fi

if [[ -n "$device" ]]; then
  app="build/DerivedData/Build/Products/Debug-iphoneos/Atelier.app"
  if (( build )) || [[ ! -d "$app" ]]; then
    say "Building the app for \"$device\" (log: $TRY/ios-build.log)…"
    say "The first time, this registers the app, its App Group and this iPhone on your Apple Developer account (team $team)."
    # Automatic signing may create the App IDs (the app and its extensions), the App Group, a development
    # certificate and profiles, and register the device: hence the provisioning flags, here and nowhere else.
    xcodebuild build -project Atelier.xcodeproj -scheme Atelier -configuration Debug \
      -destination "$destination" -derivedDataPath build/DerivedData \
      -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
      -skipPackagePluginValidation -skipMacroValidation >"$TRY/ios-build.log" 2>&1 \
      || { tail -30 "$TRY/ios-build.log" >&2
           fail "The app's build failed. Is \"$device\" connected and unlocked, and signed in to Xcode › Settings › Accounts?"; }
  fi
  # Opened by the bundle id it was built with: a build for another team has its own (Config/Local.xcconfig).
  BUNDLE_ID=$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")
  say "Installing it on \"$device\" (earlier pairings stay)…"
  xcrun devicectl device install app --device "$device" "$app" >"$TRY/device.log" 2>&1 \
    || { tail -20 "$TRY/device.log" >&2
         fail "Couldn't install the app. Is the iPhone unlocked, on the cable or this Wi-Fi, with Developer Mode on (Settings › Privacy & Security)?"; }
  xcrun devicectl device process launch --device "$device" --terminate-existing "$BUNDLE_ID" >>"$TRY/device.log" 2>&1 \
    || say "Couldn't open it (the iPhone may be locked): open Atelier Local on the iPhone yourself."
else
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
fi

say "Starting Atelier from $ATELIER_DIR (log: $TRY/atelier.log)…"
# The e2e environment (tests/e2e/env.ts: temporary home, empty zsh config, guards for claude, gh and ssh, no Keychain,
# test URLs for every service), minus what hides the window (unless --hidden) and keeps copies off the clipboard; then
# that home's preferences before the first launch: iPhone access on with the local relay, workspaces in every project
# and activities inside them.
(cd "$ATELIER_DIR" && TMPDIR="$TRY" TRY_RELAY="$RELAY_URL" TRY_PROJECT="$PROJECT" TRY_HOME_FILE="$HOME_FILE" \
  TRY_CLAUDE="$claude_bin" TRY_HIDDEN="$hidden" TRY_REMOTE="${remote_relay:+1}" \
  exec node --experimental-strip-types --no-warnings --input-type=module -e '
    import { spawn } from "node:child_process";
    import { writeFileSync } from "node:fs";
    import { homedir } from "node:os";
    import { join, resolve } from "node:path";
    const { e2eEnv } = await import("./tests/e2e/env.ts");
    const { env, home } = e2eEnv({ ATELIER_CLAUDE_BIN: process.env.TRY_CLAUDE || resolve("tests/e2e/fake-claude.pl") });
    // The e2e environment reads the history of Claude from an empty folder; a real claude writes its transcripts in
    // the folder of the default account (no CLAUDE_CONFIG_DIR reaches it): read there, or no conversation ever shows.
    if (process.env.TRY_CLAUDE) env.ATELIER_TEST_CLAUDE_PROJECTS = join(homedir(), ".claude", "projects");
    if (process.env.TRY_HIDDEN !== "1") delete env.ATELIER_TEST_BACKGROUND;
    delete env.ATELIER_TEST_CLIPBOARD_LOG;
    // The e2e environment points the real relay address at a closed port, so no test ever reaches it; --relay is
    // the one case that asks for an online relay on purpose.
    if (process.env.TRY_REMOTE === "1") env.ATELIER_TEST_RELAY_URL = process.env.TRY_RELAY;
    const prefs = { remoteAccess: true, remoteRelay: process.env.TRY_RELAY, workspacesEverywhere: true, wsActivities: true };
    writeFileSync(join(home, "preferences.json"), JSON.stringify(prefs), { mode: 0o600 });
    writeFileSync(process.env.TRY_HOME_FILE, home);
    const child = spawn("node_modules/.bin/electron-vite", ["dev", "--", `--project=${process.env.TRY_PROJECT}`], { env, stdio: "inherit" });
    child.on("exit", (code) => process.exit(code ?? 1));
  ') >"$TRY/atelier.log" 2>&1 &
ATELIER_PID=$!

if [[ -n "$device" && -n "$remote_relay" ]]; then
  cat <<EOF

$(printf '\033[1m')Ready.$(printf '\033[0m') Atelier opens on the project "iphone-demo" (workspaces on), on the relay $RELAY_URL; the app is on "$device".
  1. In the app's Settings, unpair a computer left from an earlier try.
  2. In Atelier on the Mac, click Pair iPhone… (Settings › iPhone, or the command palette): it shows a code and a QR
     code. On the iPhone, tap Scan QR code and scan it (allow the camera).
  3. In Atelier on the Mac, click Allow.
  4. Turn the iPhone's Wi-Fi off: everything keeps working over the mobile network, through the online relay.
  5. On the iPhone, tap + next to Workspace 1: start a session or a terminal, or make an activity (New Activity…);
     Atelier shows it there too. Touch and hold a workspace or an activity to rename it; swipe a row to move it.
EOF
elif [[ -n "$device" ]]; then
  cat <<EOF

$(printf '\033[1m')Ready.$(printf '\033[0m') Atelier opens on the project "iphone-demo" (workspaces on); the app is on "$device".
  1. Put the iPhone on the same Wi-Fi as this Mac.
  2. In Atelier on the Mac, click Pair iPhone… (Settings › iPhone, or the command palette): it shows a code and a QR
     code. On the iPhone, tap Scan QR code and scan it (allow the camera), or tap Enter code, type the code and set
     Relay to $RELAY_URL. A computer left from an earlier try can be unpaired in the app's Settings.
  3. When the iPhone asks to find devices on your local network, tap Allow. If it then can't reach the relay, tap
     Try again.
  4. In Atelier on the Mac, click Allow. If the Mac asks whether workerd (the relay) may accept incoming network
     connections, click Allow too.
  5. On the iPhone, tap + next to Workspace 1: start a session or a terminal, or make an activity (New Activity…);
     Atelier shows it there too. Touch and hold a workspace or an activity to rename it; swipe a row to move it.
EOF
else
  cat <<EOF

$(printf '\033[1m')Ready.$(printf '\033[0m') Atelier opens on the project "iphone-demo" (workspaces on); the "$SIMULATOR" simulator runs the app.
  1. In Atelier, click Pair iPhone… (Settings › iPhone, or the command palette): it shows a code and a QR code.
  2. On the "$SIMULATOR" simulator, tap Enter code and type that code.
  3. In Atelier, click Allow.
  4. On the phone, tap + next to Workspace 1: start a session or a terminal, or make an activity (New Activity…);
     Atelier shows it there too. Touch and hold a workspace or an activity to rename it; swipe a row to move it.
EOF
fi
if (( lan )) && [[ -z "$device" ]]; then
  printf '  On an iPhone on this Wi-Fi (a Debug build): scan the QR code, or type the code with Relay set to %s.\n' "$RELAY_URL"
fi
if [[ -n "$claude_bin" ]]; then
  printf '  Claude sessions run your real Claude Code (%s) on your default account, only once you start one\n' "$claude_bin"
  printf '  (it may first ask whether you trust the folder: answer on the phone). The project is deleted at the end;\n'
  printf '  the conversation stays in Claude'"'"'s history. --fake-claude runs the test stand-in instead.\n'
else
  printf '  Claude sessions run the test stand-in for Claude Code: nothing runs on your account.\n'
fi
if [[ -n "$device" && -n "$remote_relay" ]]; then
  printf '\nCtrl+C stops Atelier (the online relay stays); the app stays on the iPhone.\n'
elif [[ -n "$device" ]]; then
  printf '\nCtrl+C stops the relay and Atelier; the app stays on the iPhone.\n'
else
  printf '\nCtrl+C stops everything.\n'
fi

# Until Ctrl+C, or until that Atelier quits.
wait "$ATELIER_PID" || true
ATELIER_PID=""
say "Atelier quit."
