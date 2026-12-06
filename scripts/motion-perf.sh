#!/usr/bin/env bash
# The motion's hitches, measured on your own iPhone: MotionPerformanceTests plays each moment five times against the
# fake host and records its animation signpost, and scrolls the sessions list and a conversation (what their rows cost
# at rest); this prints, per moment, the hitch time ratio (milliseconds of hitches per second of animation) and the frame
# rate, against the bar: under 5 ms/s, Apple's "good", and the app's CPU use over the conversation's scroll. The app
# is the Debug build (the fake host is in it) compiled with -O, so the numbers are realistic.
#
# It is the second way, after try-local.sh --device, to install on a device: it builds the app and its UI test runner,
# signed for the team in Config/Local.xcconfig, installs both on the named iPhone and no other, and leaves them there
# ("Atelier Local" replaces the Atelier installed; earlier pairings stay). The first run may register the test runner
# on that team's Apple Developer account, hence the provisioning flags. The iPhone: on the cable, unlocked and awake for
# the whole run (the tests relaunch the app and turn it to landscape), Developer Mode on, this Mac trusted,
# Settings › Developer › Enable UI Automation on, rotation not locked, Low Power Mode off. Hitches and frame rate come
# only from a device: on a simulator XCTest reports the intervals' durations alone.
#   scripts/motion-perf.sh --device <UDID or name>
#                                    today's tree: about 10–15 minutes (a build, then 8 minutes of tests). A name is
#                                    looked up with devicectl (read only) and must name one iPhone
#   scripts/motion-perf.sh --device <UDID or name> --baseline main
#                                    and first the same flows on that ref, side by side, about 5 minutes more: a
#                                    temporary worktree in .scratch/, removed at the end. A moment the ref has no
#                                    signpost for is left out there; entering a session also compares through the
#                                    system's navigation transition (the push), and the list's scroll through the
#                                    system's scroll signposts, which every build has. The bar's second half: no more
#                                    than 1 ms/s above the ref ("worse"); the table names the moments it couldn't
#                                    compare. The conversation's rows need a ref whose fake host has the rich reply
#                                    (-FakeHostRichReply): elsewhere its test skips and they show as missing on that
#                                    side. Once the selectable conversation text is in main, --baseline main has it
#   scripts/motion-perf.sh --simulator [--baseline <ref>]
#                                    a free shared test simulator instead (claimed through scripts/simulators.sh): it
#                                    checks the script and the tests, its numbers aren't the bar
#   scripts/motion-perf.sh --results <xcresult> [--baseline-results <xcresult>]
#                                    only the table, from result bundles already made
#   --dry-run                        says what it would build and run, then stops
# Result bundles and logs: build/motion-perf/.
set -euo pipefail

cd "$(dirname "$0")/.."
# Physical paths: they are compared with what `git worktree list` prints.
REPO="$(pwd -P)"
OUT="$REPO/build/motion-perf"
MOMENTS=(launch enter newSession state sheet split selector)
BAR=5
# Worse than the baseline: today's ratio above the baseline's by more than this (ms/s), beyond the runs' noise.
WORSE_BY=1

fail() { echo "error: $*" >&2; exit 1; }
say() { echo "$*" >&2; }

device=""
simulator=0
baseline=""
results=""
baseline_results=""
dry=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --device)
      [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || fail "--device needs the iPhone's UDID or name (as Xcode › Devices shows it)."
      device="$2"; shift 2 ;;
    --simulator) simulator=1; shift ;;
    --baseline)
      [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || fail "--baseline needs a git ref (main, a commit…)."
      baseline="$2"; shift 2 ;;
    --results)
      [[ $# -ge 2 && -d "${2:-}" ]] || fail "--results needs a result bundle (.xcresult)."
      results="$2"; shift 2 ;;
    --baseline-results)
      [[ $# -ge 2 && -d "${2:-}" ]] || fail "--baseline-results needs a result bundle (.xcresult)."
      baseline_results="$2"; shift 2 ;;
    --dry-run) dry=1; shift ;;
    -h | --help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
    *) fail "Unknown option $1 (--device <UDID or name>, --simulator, --baseline <ref>, --results <xcresult>, --baseline-results <xcresult>, --dry-run)." ;;
  esac
done

# The table: one row per moment (entering a session twice: its signpost, then the system's push), today's average
# over the runs and the baseline's beside it. Reads `xcresulttool` JSON: the metrics, and the tests for why a moment
# has none (skipped, failed).
table() {
  local current="$1" base="${2:-}" label="${3:-baseline}" bar_applies="${4:-1}" files=() bundle
  mkdir -p "$OUT/json"
  for bundle in "$current" "$base"; do
    if [[ -z "$bundle" ]]; then files+=("" ""); continue; fi
    local name; name=$(basename "$bundle" .xcresult)
    xcrun xcresulttool get test-results metrics --path "$bundle" --compact >"$OUT/json/$name-metrics.json"
    xcrun xcresulttool get test-results tests --path "$bundle" --compact >"$OUT/json/$name-tests.json"
    files+=("$OUT/json/$name-metrics.json" "$OUT/json/$name-tests.json")
  done
  /usr/bin/python3 -I - "${files[@]}" "$label" "$bar_applies" "$BAR" "$WORSE_BY" <<'PY'
import json, sys

cur_metrics, cur_tests, base_metrics, base_tests, label, bar_applies, bar, worse_by = sys.argv[1:9]
bar, worse_by = float(bar), float(worse_by)
bar_applies = bar_applies == "1"

# (row, test, which metrics: the moment's signpost, the system's navigation transition, or a list's own scroll,
# dragged and gliding: every row's cost at rest, which every build has; the sessions list's, then a conversation's)
ROWS = [("launch", "testLaunchHitches", "signpost"), ("enter", "testEnterHitches", "signpost"),
        ("enter (push)", "testEnterHitches", "push"), ("newSession", "testNewSessionHitches", "signpost"),
        ("state", "testStateHitches", "signpost"), ("sheet", "testSheetHitches", "signpost"),
        ("split", "testSplitHitches", "signpost"), ("selector", "testSelectorHitches", "signpost"),
        ("scroll (drag)", "testListScrollHitches", "drag"), ("scroll (glide)", "testListScrollHitches", "glide"),
        ("conversation (drag)", "testConversationScrollHitches", "drag"),
        ("conversation (glide)", "testConversationScrollHitches", "glide")]
# The test whose app CPU use is printed under the table: on a simulator, which reports no hitches, the cost it shows.
CPU_TEST = "testConversationScrollHitches"
# What a row's metrics are called when it isn't a moment's signpost: the letters its name or identifier holds.
SYSTEM = {"push": ("navigationtransition",), "drag": ("scroll", "drag"), "glide": ("scroll", "decel")}
MISSING = {"signpost": "no signpost for it", "push": "no navigation transition", "drag": "no scroll dragging",
           "glide": "no scroll deceleration"}


def load(path):
    if not path:
        return None
    with open(path) as f:
        return json.load(f)


def short(identifier):
    return identifier.split("/")[-1].removesuffix("()")


def metrics(data):
    out = {}
    for test in data or []:
        found = out.setdefault(short(test["testIdentifier"]), [])
        for run in test.get("testRuns", []):
            found += run.get("metrics", [])
    return out


def outcomes(data):
    """Each test case's result, and the first message under it (why it was skipped or failed)."""
    out = {}

    def walk(node):
        if node.get("nodeType") == "Test Case":
            notes = [c.get("name", "") for c in node.get("children", []) if c.get("nodeType") != "Repetition"]
            out[short(node.get("nodeIdentifier", node["name"]))] = (node.get("result", "?"), notes[0] if notes else "")
        for child in node.get("children", []):
            walk(child)

    for node in (data or {}).get("testNodes", []):
        walk(node)
    return out


def letters(text):
    return "".join(c for c in text.lower() if c.isalnum())


def name_of(metric):
    """The metric's name before the parenthesis, letters only: `Hitch Time Ratio (enter)` is `hitchtimeratio`."""
    return letters(metric.get("displayName", "").split(" (")[0])


def mine(found, kind):
    """The moment's signpost's metrics (`signpost`), or the system's: its push's, the list's scroll dragged or gliding."""
    def named(metric, parts):
        text = letters(metric.get("displayName", "") + metric.get("identifier", ""))
        return all(part in text for part in parts)
    if kind == "signpost":
        return [m for m in found if not any(named(m, parts) for parts in SYSTEM.values())]
    return [m for m in found if named(m, SYSTEM[kind])]


def value(found, test):
    """The average of the first metric whose name passes `test`."""
    for metric in found:
        if test(name_of(metric)) and metric.get("measurements"):
            m = metric["measurements"]
            return sum(m) / len(m)
    return None


def cell(found, outcome, kind):
    found = mine(found, kind)
    hitches = value(found, lambda n: n.startswith("hitch") and "ratio" in n)
    fps = value(found, lambda n: "framerate" in n)
    duration = value(found, lambda n: n == "duration")
    note = ""
    if not found:
        result, message = outcome or ("not run", "")
        message = message.removeprefix("Test skipped - ")
        if result == "Passed":
            # It ran, with nothing to read for this row (a build without the moment's signpost).
            note = MISSING[kind]
        else:
            note = f"{result.lower()}: {message}" if message else result.lower()
    elif hitches is None:
        # Named, so a new name XCTest gives the ratio shows here.
        note = "no hitch data, only " + ", ".join(sorted({m.get("displayName", "?") for m in found}))
    return hitches, fps, duration, note


def number(x, digits=1):
    return "—" if x is None else f"{x:.{digits}f}"


current, current_outcomes = metrics(load(cur_metrics)), outcomes(load(cur_tests))
has_base = bool(base_metrics)
base, base_outcomes = metrics(load(base_metrics)), outcomes(load(base_tests))

head = ["moment", "hitches ms/s", "fps", "duration s"]
if has_base:
    head += [f"{label} ms/s", f"{label} fps", f"{label} duration s"]
head += ["verdict", "note"]
rows, failed, compared, uncompared = [], False, [], []
for row, test, kind in ROWS:
    hitches, fps, duration, note = cell(current.get(test, []), current_outcomes.get(test), kind)
    line = [row, number(hitches), number(fps, 0), number(duration, 2)]
    # The bar: under `bar` ms/s, and with a baseline no worse than it by more than `worse_by`.
    verdict = [] if hitches is None or hitches < bar else [f"FAIL (>= {bar:g})"]
    if has_base:
        b_hitches, b_fps, b_duration, b_note = cell(base.get(test, []), base_outcomes.get(test), kind)
        line += [number(b_hitches), number(b_fps, 0), number(b_duration, 2)]
        if b_hitches is not None and hitches is not None:
            compared.append(row)
            if hitches > b_hitches + worse_by:
                verdict.append(f"worse (+{hitches - b_hitches:.1f})")
        else:
            uncompared.append(row)
            # No silent gap: why this moment has no comparison.
            missing = f"{label}: {b_note}" if b_hitches is None and b_note else ""
            note = "; ".join(n for n in (note, missing or f"not compared with {label}") if n)
    if hitches is not None and (hitches >= bar or any(v.startswith("worse") for v in verdict)):
        failed = True
    if hitches is not None and not verdict:
        verdict = ["pass"]
    line += [", ".join(verdict) if verdict else "—", note[:120]]
    rows.append(line)

widths = [max(len(r[i]) for r in [head] + rows) for i in range(len(head))]
for r in [head] + rows:
    print("  ".join(c.ljust(widths[i]) if i in (0, len(head) - 2, len(head) - 1) else c.rjust(widths[i])
                    for i, c in enumerate(r)).rstrip())
print(f"\nThe bar: under {bar:g} ms/s of hitches" + (f", and no more than {worse_by:g} ms/s above {label}." if has_base else "."))
if has_base:
    print(f"Compared with {label}: {', '.join(compared) or 'none'}.")
    print(f"No comparison with {label} (no numbers on one side): {', '.join(uncompared) or 'none'}.")
if not bar_applies:
    print("A simulator: XCTest reports no hitches or frame rate there, only durations; the bar is for a phone.")
# The app's CPU over the conversation's scroll, per run: its time, and its instructions (the steadier of the two).
for name, unit, scale, digits, what in (("cputime", "s", 1, 3, "CPU time"),
                                        ("cpuinstructionsretired", "M", 1e-3, 0, "instructions")):
    cpu = value(current.get(CPU_TEST, []), lambda n: n == name)
    if cpu is None:
        continue
    b_cpu = value(base.get(CPU_TEST, []), lambda n: n == name) if has_base else None
    against = f" ({label}: {b_cpu * scale:.{digits}f} {unit}, {(cpu / b_cpu - 1) * 100:+.1f} %)" if b_cpu else ""
    print(f"The conversation's scroll, the app's {what} per run: {cpu * scale:.{digits}f} {unit}{against}.")
sys.exit(1 if failed and bar_applies else 0)
PY
}

# Only the table, from bundles already made.
if [[ -n "$results" ]]; then
  table "$results" "$baseline_results" "${baseline:-baseline}" 1
  exit
fi
[[ -n "$baseline_results" ]] && fail "--baseline-results goes with --results."

[[ -n "$device" && "$simulator" == 1 ]] && fail "--device or --simulator, not both."
[[ -n "$device" || "$simulator" == 1 ]] || fail "Which iPhone? --device <UDID or name> (or --simulator to check the script)."

provisioning=()
if [[ -n "$device" ]]; then
  # The signing team: Config/Local.xcconfig (git-ignored), never the example's placeholder.
  # `|| true`: without the file, sed fails and pipefail would end the script before the message below.
  team=$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*\([A-Z0-9]\{10\}\).*/\1/p' \
    Config/Local.xcconfig 2>/dev/null | tail -1 || true)
  [[ -n "$team" && "$team" != ABCDE12345 ]] \
    || fail "No signing team: copy Config/Local.xcconfig.example to Config/Local.xcconfig and set DEVELOPMENT_TEAM."
  # A device by its UDID (00008110-001A2B3C4D5E801E, or 40 hex digits on older iPhones) or its name, which is
  # looked up in CoreDevice's list (only read) and turned into that one iPhone's UDID: two named alike are refused
  # rather than one picked. platform=iOS with an id never matches a simulator, and xcodebuild touches only the
  # device it names.
  where="\"$device\""
  if [[ ! "$device" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$ && ! "$device" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    mkdir -p "$OUT"
    xcrun devicectl list devices --quiet --timeout 30 --json-output "$OUT/devices.json" >/dev/null 2>&1 \
      || fail "devicectl couldn't list the devices: pass the iPhone's UDID (Xcode › Devices) with --device."
    resolved=$(/usr/bin/python3 -I - "$OUT/devices.json" "$device" <<'PY'
import json, sys

path, wanted = sys.argv[1:3]
with open(path) as f:
    devices = json.load(f).get("result", {}).get("devices", [])
found = []
for device in devices:
    # The `properties` dictionary, or the older keys it replaces.
    props = device.get("properties") or {}
    hardware = props.get("hardware") or device.get("hardwareProperties") or {}
    name = (props.get("state") or {}).get("name") or (device.get("deviceProperties") or {}).get("name") or ""
    if hardware.get("reality") == "physical" and hardware.get("platform") == "iOS" \
            and name.casefold() == wanted.casefold() and hardware.get("udid"):
        found.append(hardware["udid"])
if len(found) != 1:
    print("error: " + (f"no iPhone named \"{wanted}\" is known to this Mac" if not found else
                       f"{len(found)} iPhones are named \"{wanted}\" ({', '.join(found)}): pass one's UDID"),
          file=sys.stderr)
    sys.exit(1)
print(found[0])
PY
    ) || fail "Which iPhone? --device <UDID or name> (as Xcode › Devices shows it)."
    say "\"$device\" is the iPhone $resolved."
    where="\"$device\" ($resolved)"
    device="$resolved"
  fi
  destination="platform=iOS,id=$device"
  # Automatic signing may create the test runner's App ID and profile and register the device.
  provisioning=(-allowProvisioningUpdates -allowProvisioningDeviceRegistration)
else
  destination="platform=iOS Simulator,id=<a free test simulator>"
  where="a test simulator"
fi

[[ -z "$baseline" ]] || git rev-parse --verify --quiet "$baseline^{commit}" >/dev/null \
  || fail "No such git ref: $baseline"

# The moments a tree's app signs, comma-separated (or `none`): those whose animation interval it begins. A ref is read
# from git, a folder from its files (today's tree, uncommitted changes included).
signed_in() {
  local found=() moment
  for moment in "${MOMENTS[@]}"; do
    if [[ "$1" == ref:* ]]; then
      git grep -qF "MotionSignposts.interval(.$moment)" "${1#ref:}" -- App/Sources 2>/dev/null && found+=("$moment")
    else
      grep -rqsF "MotionSignposts.interval(.$moment)" "$1/App/Sources" && found+=("$moment")
    fi
  done
  if (( ${#found[@]} )); then (IFS=,; echo "${found[*]}"); else echo none; fi
}

stamp=$(date +%Y%m%d-%H%M%S)
current_bundle="$OUT/MotionPerf-$stamp.xcresult"
baseline_bundle="$OUT/MotionPerf-$stamp-baseline.xcresult"
base_dir="$REPO/.scratch/motion-perf-baseline"

if (( dry )); then
  say "On $where ($destination):"
  if [[ -n "$baseline" ]]; then
    say "  1. $baseline, in a temporary worktree ($base_dir) with today's MotionPerformanceTests.swift:"
    say "     signposts: $(signed_in "ref:$baseline"); build Debug -O, run MotionPerformanceTests → $baseline_bundle"
  fi
  say "  $([[ -n "$baseline" ]] && echo 2 || echo 1). Today's tree: signposts: $(signed_in "$REPO")"
  say "     build Debug -O, run MotionPerformanceTests → $current_bundle"
  say "  Then the table (hitch time ratio and frame rate per moment, bar < $BAR ms/s)."
  exit 0
fi

mkdir -p "$OUT"

# Whether the baseline's folder is a worktree of this repository. The list is read whole first: `grep -q` quitting at
# the first match can end git with SIGPIPE, which pipefail reports as a failure.
is_baseline_worktree() {
  local list
  list=$(git worktree list --porcelain)
  grep -qxF "worktree $base_dir" <<<"$list"
}

# Whatever happens: the baseline's worktree goes (only if this script made it), the simulator is freed, and the
# script still ends with its own status.
cleanup() {
  local status=$?
  if is_baseline_worktree; then
    git worktree remove --force "$base_dir" || say "warning: couldn't remove the worktree $base_dir"
  fi
  [[ "$simulator" == 1 ]] && release_simulator
  exit "$status"
}
trap cleanup EXIT

if (( simulator )); then
  # shellcheck source=scripts/simulators.sh
  source scripts/simulators.sh
  claim_simulator
  destination="platform=iOS Simulator,id=$SIMULATOR_UDID"
  # Silent, as every test run: a simulator plays its sounds through the Mac's speakers.
  xcrun simctl boot "$SIMULATOR_UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$SIMULATOR_UDID" -b >/dev/null 2>&1 || true
  for setting in keyboard keyboard-audio; do
    xcrun simctl spawn "$SIMULATOR_UDID" defaults write com.apple.preferences.sounds "$setting" -bool NO
  done
fi

# Progress: each test as it ends, and its averages for hitches and duration as XCTest reports them.
progress() {
  awk '/^Test [Cc]ase .*(passed|failed|skipped)/ { print; fflush(); next }
    /measured \[/ && tolower($0) ~ /hitch.*ratio|duration/ && match($0, /\[[^]]*\] average: [0-9.]+/) {
      print "  " substr($0, RSTART, RLENGTH); fflush() }' || true
}

# Builds a tree (Debug, -O) and runs MotionPerformanceTests in it, into the result bundle `$3`. A test that fails
# still leaves the others' numbers: the status says so, the table follows.
measure_tree() {
  local dir="$1" label="$2" bundle="$3" signed log status=0
  signed=$(signed_in "$4")
  log="${bundle%.xcresult}.log"
  say "[$label] Building the app and its tests (Debug, -O) for $where (log: $log)…"
  (cd "$dir" && xcodebuild build-for-testing -project Atelier.xcodeproj -scheme Atelier -configuration Debug \
    -destination "$destination" -derivedDataPath "$dir/build/MotionPerfData" \
    ${provisioning[@]+"${provisioning[@]}"} -skipPackagePluginValidation -skipMacroValidation \
    SWIFT_OPTIMIZATION_LEVEL=-O) >"$log" 2>&1 \
    || { tail -30 "$log" >&2
         fail "[$label] The build failed. Is $where connected and unlocked, and signed in to Xcode › Settings › Accounts?"; }
  say "[$label] Measuring on $where (signposts: $signed)…"
  # The tests see these without the prefix.
  (cd "$dir" && TEST_RUNNER_ATELIER_PERF=1 TEST_RUNNER_ATELIER_PERF_SIGNPOSTS="$signed" \
    xcodebuild test-without-building -project Atelier.xcodeproj -scheme Atelier -configuration Debug \
    -destination "$destination" -derivedDataPath "$dir/build/MotionPerfData" -resultBundlePath "$bundle" \
    -only-testing:AtelierUITests/MotionPerformanceTests -parallel-testing-enabled NO \
    -skipPackagePluginValidation -skipMacroValidation) 2>&1 | tee -a "$log" | progress || status=$?
  [[ -d "$bundle" ]] || { tail -30 "$log" >&2; fail "[$label] No results: the run didn't start (log: $log)."; }
  (( status == 0 )) || say "[$label] Some tests failed (log: $log); the table shows what was measured."
  return 0
}

# The baseline first: the phone warms up over a run, so today's build is measured on the warmer phone, never the
# cooler one, and it is the one left installed.
if [[ -n "$baseline" ]]; then
  if [[ -e "$base_dir" ]]; then
    is_baseline_worktree || fail "$base_dir exists and isn't a worktree this script made: move it away first."
    git worktree remove --force "$base_dir"
  fi
  say "[$baseline] A temporary worktree at ${base_dir}…"
  mkdir -p "$(dirname "$base_dir")"
  git worktree add --detach --quiet "$base_dir" "$baseline"
  [[ -x "$base_dir/scripts/generate.sh" ]] || fail "$baseline has no scripts/generate.sh to make its project with."
  # The same flows: today's tests, the signing team, and the project generated with them.
  cp Tests/AtelierUITests/MotionPerformanceTests.swift "$base_dir/Tests/AtelierUITests/"
  [[ -f Config/Local.xcconfig ]] && cp Config/Local.xcconfig "$base_dir/Config/"
  ln -s "$REPO/.tools" "$base_dir/.tools"
  (cd "$base_dir" && scripts/generate.sh >/dev/null)
  measure_tree "$base_dir" "$baseline" "$baseline_bundle" "ref:$baseline"
  git worktree remove --force "$base_dir"
fi

measure_tree "$REPO" "today" "$current_bundle" "$REPO"

echo
if [[ -n "$baseline" ]]; then
  table "$current_bundle" "$baseline_bundle" "$baseline" "$(( simulator ? 0 : 1 ))"
else
  table "$current_bundle" "" "" "$(( simulator ? 0 : 1 ))"
fi
