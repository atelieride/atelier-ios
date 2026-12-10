#!/usr/bin/env python3
"""The UI tests for scripts/test.sh: which exist, which a change can affect, and how to share them out across the
claimed simulators so they finish close together.

  scripts/ui_tests.py plan --simulators N --mode all|ui|affected   one line of -only-testing arguments per simulator
  scripts/ui_tests.py durations <result bundle>                     refresh Tests/AtelierUITests/durations.tsv
Tests: python3 -I -m unittest discover -s scripts/tests
"""
import argparse
import json
import os
import re
import statistics
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UI_FOLDER = ROOT / "Tests/AtelierUITests"
DURATIONS = UI_FOLDER / "durations.tsv"

# Classes that run only through their own scripts (live-e2e.sh, push-check.sh, motion-perf.sh): elsewhere they skip.
SEPARATE = {"AtelierLiveTests", "PushCheckTests", "MotionPerformanceTests"}
# The unit tests: one item of a shard, about this long.
UNIT_SECONDS = 45

# A change to one of these can reach every screen: it selects every UI test.
FOUNDATIONS = (
    "App/Sources/App/", "App/Sources/Theme/", "App/Info", "App/Resources/", "App/Assets",
    "Sources/AtelierCore/Store/", "Sources/AtelierCore/Protocol/", "Sources/AtelierCore/Fake/",
    "Sources/AtelierCore/Support/", "Sources/AtelierCore/Channel/", "Sources/AtelierCore/Noise/",
    "Sources/AtelierCore/Relay/", "Tests/AtelierUITests/UITestSupport.swift", "Atelier.xcodeproj/",
    "Package.swift", "Package.resolved", "project.yml",
)
# A change to one of these no UI test can notice (the unit tests, which always run, cover the rest).
NO_UI = ("docs/", "scripts/", "Tests/AtelierCoreTests/", "Tests/Fixtures/", "Tests/AtelierUITests/durations.tsv",
         ".github/", ".gitignore", ".scratch/")

TERMINAL_TESTS = (
    "AtelierUITests/Terminal|FitToDevice|Flick|ClaudeSessionScreen|OpenTerminal",
    "MotionUITests/Terminal|BarsDot|SwitchingSessions|Split",
    "LookUITests/Terminals|CustomizeOnThisPhone",
    "WidgetLinkUITests/OpensTheTerminal|LinkAtLaunch",
    "ImageUITests/Terminal",
)
# A Claude session's conversation: its rows, cards and composer in both styles, the older Atelier that opens the
# terminal instead, the new sessions that open on their conversation, and the ways into its changes (the files pill
# in its bottom row, ··· › Changes).
CONVERSATION_TESTS = (
    "AtelierUITests/Conversation|OlderAtelier|ToolRow|OlderPages|StatusBarTap|Prompt|StopWhile|NewMessages|TextLeft|"
    "Permission|Question|Card|RefusedRead|NewSession|TerminalStyle",
    "WidgetLinkUITests/Conversation",
    "ImageUITests",
    "ComposerUITests",
    "ChangesUITests/Pill|Menu|CountsChange",
    "SelectionUITests",
)

# Each area: the files it owns (path prefixes) and the UI tests that show it, as "Class" or "Class/pattern" (a regular
# expression searched in the test's name). A new source folder or UI test class gets its line here; a file no area
# owns selects every UI test, so a missing line costs time, never a test. A file belongs to the first area whose
# prefix it starts with: a file an area claims inside another's folder comes before that folder's area.
AREAS = [
    # Voice mode: its screen and engine, the fake computer's voice and the silent stand-in for the microphone, the Live
    # Activity's views and buttons, and the Debug voice check (before "widgets", which owns the rest of the widget
    # extension and of the Debug folder).
    ("voice", ("App/Sources/Voice/", "Sources/AtelierCore/Voice/", "Sources/AtelierCore/Fake/FakeVoice.swift",
               "Sources/AtelierCore/Fake/FakeSpeechEngine.swift", "Extensions/Widgets/Shared/Voice",
               "Extensions/Widgets/VoiceLiveActivity.swift", "App/Sources/Debug/VoiceCheckScreen.swift"),
     ("VoiceUITests",)),
    # Images from the phone: the pasteboard, the Photos picker's stand-ins and their preparation, for the composer and
    # the live terminal alike.
    ("images", ("App/Sources/Images/", "Sources/AtelierCore/Images/"), CONVERSATION_TESTS + TERMINAL_TESTS),
    ("terminal", ("App/Sources/Terminal/", "Sources/AtelierCore/Terminal/"), TERMINAL_TESTS),
    # The screen every session opens on: a Claude session's conversation, else its terminal.
    ("session screen", ("App/Sources/Conversation/SessionScreen.swift",), TERMINAL_TESTS + CONVERSATION_TESTS),
    # The conversation's views, the Markdown its replies are read with, and what the fake host received, the
    # stand-in pasteboard holds and the stand-in browser opened (its UI tests read them).
    ("conversation", ("App/Sources/Conversation/", "Sources/AtelierCore/Conversation/",
                      "App/Sources/Debug/FakeHostProbe.swift", "App/Sources/Debug/PasteboardProbe.swift",
                      "App/Sources/Debug/OpenedLinkProbe.swift"),
     CONVERSATION_TESTS),
    # A session's changed files and each file's lines; the scopes sit in the sidebar's folder, so this comes first.
    ("changes", ("App/Sources/Changes/", "Sources/AtelierCore/Sidebar/ChangeScope.swift"), ("ChangesUITests",)),
    # The home and its control center (To review's files buttons open Changes).
    ("sessions", ("App/Sources/Sessions/", "Sources/AtelierCore/Sidebar/"), (
        "AtelierUITests",
        "NewSessionUITests",
        "ChangesUITests/ToReview|NoPill",
        "MotionUITests/Row|Cue|NewSession|Spark|Wave|Waiting|Breathe|Selector|Pill|Sheet|Split|State|Rise|Turn|Glide",
        "WidgetLinkUITests/NewSession|Answer|Allow|Deny",
        "LookUITests/DressesLikeTheComputer",
    )),
    # "Try without a computer": the demo on the made-up computer, and the welcome's way into it.
    ("demo", ("App/Sources/Demo/",), ("DemoUITests", "MotionUITests/Welcome")),
    ("pairing", ("App/Sources/Pairing/", "Sources/AtelierCore/Pairing/", "Sources/AtelierCore/Link/"), (
        "AtelierUITests/Pairing|Code|Scanner|Declined|Notifications|Lock|Unpair|NotOnline",
        "MotionUITests/Welcome|Lock|Landing|ALinkAtLaunch",
    )),
    ("settings", ("App/Sources/Settings/",), (
        "AtelierUITests/Settings|Lock|Unpair|Usage",
        "LookUITests",
        "AppIconUITests",
        "MotionUITests/LaunchAnimationSetting|Reduce|Reduced|MotionProbes",
    )),
    # "What's new" after an update, and the notes it ships.
    ("whats new", ("App/Sources/WhatsNew/", "Sources/AtelierCore/WhatsNew/", "CHANGELOG.md"), ("WhatsNewUITests",)),
    ("motion", ("App/Sources/Motion/", "Sources/AtelierCore/Motion/"), ("MotionUITests",)),
    ("look", ("Sources/AtelierCore/Look/",), ("LookUITests", "AppIconUITests", "WidgetGalleryUITests")),
    ("widgets", ("Extensions/Widgets/", "Sources/AtelierCore/Widgets/", "App/Sources/Debug/"), (
        "WidgetGalleryUITests", "WidgetLinkUITests", "LookUITests/Widgets",
    )),
    ("notifications", ("Extensions/Notifications/", "Sources/AtelierCore/Push/"), (
        "AtelierUITests/Notifications",
        "WidgetLinkUITests/Notification",
    )),
]

# A top-level type or extension (column 0), and a test method inside it.
TYPE_LINE = re.compile(r"^(?:(?:final|public|open|private|fileprivate|internal)\s+)*"
                       r"(class|extension|struct|enum|actor|protocol)\s+(\w+)")
TEST_LINE = re.compile(r"^\s+(?:@\w+\s+)*func\s+(test\w*)\s*\(\s*\)")


def read_tests(folder=UI_FOLDER):
    """Every UI test as "Class/test", from the sources."""
    return sorted({test for path in sorted(Path(folder).glob("*.swift")) for test in tests_of_file(path)})


def classes_in(path):
    """The classes a test file declares tests in."""
    return {test.split("/")[0] for test in tests_of_file(path)}


def tests_of_file(path):
    """A file's UI tests as "Class/test": a test belongs to the class or extension around it."""
    owner, tests = None, []
    for line in Path(path).read_text().splitlines():
        kind = TYPE_LINE.match(line)
        if kind:
            owner = kind.group(2)
            continue
        test = TEST_LINE.match(line)
        if test and owner and owner not in SEPARATE:
            tests.append(f"{owner}/{test.group(1)}")
    return tests


def load_durations(path=DURATIONS):
    durations = {}
    try:
        lines = Path(path).read_text().splitlines()
    except FileNotFoundError:
        return durations
    for line in lines:
        if not line.strip() or line.startswith("#"):
            continue
        name, seconds = line.split("\t")
        durations[name] = float(seconds)
    return durations


def save_durations(path, durations):
    lines = ["# Seconds each UI test took in a full run: scripts/test.sh shares the tests out by them.",
             "# Refresh: scripts/ui_tests.py durations <build/Results-iphone-….xcresult>"]
    lines += [f"{name}\t{seconds:.1f}" for name, seconds in sorted(durations.items())]
    Path(path).write_text("\n".join(lines) + "\n")


def durations_from(tree):
    """Each passed test case's duration, from `xcresulttool get test-results tests` JSON."""
    found = {}

    def walk(node, suite):
        if node.get("nodeType") == "Test Suite":
            suite = node.get("name")
        if node.get("nodeType") == "Test Case" and node.get("result") == "Passed" and suite:
            name = node.get("name", "").removesuffix("()")
            found[f"{suite}/{name}"] = round(float(node.get("durationInSeconds") or 0), 1)
        for child in node.get("children") or []:
            walk(child, suite)

    for node in tree.get("testNodes", []):
        walk(node, None)
    return found


def learned(durations, tree):
    """`durations` with what a run measured put in."""
    return {**durations, **durations_from(tree)}


def cache_path():
    """The durations runs measured, shared by every worktree (the git common dir) and never committed."""
    common = git("rev-parse", "--path-format=absolute", "--git-common-dir").strip()
    return Path(common) / "ui-durations.tsv"


def known_durations():
    return {**load_durations(DURATIONS), **load_durations(cache_path())}


def bundle_json(*args):
    return json.loads(subprocess.run(["xcrun", "xcresulttool", "get", "test-results", *args], check=True,
                                     capture_output=True, text=True).stdout)


def duration_of(test, durations):
    if test in durations:
        return durations[test]
    return statistics.median(durations.values()) if durations else 20


def plan(tests, simulators, durations, unit):
    """The tests shared out across `simulators` shards, longest first onto the least loaded one."""
    items = [(duration_of(t, durations), f"AtelierUITests/{t}") for t in tests]
    if unit:
        items.append((UNIT_SECONDS, "AtelierCoreTests"))
    items.sort(key=lambda item: (-item[0], item[1]))
    shards = [[] for _ in range(max(1, simulators))]
    loads = [0.0] * len(shards)
    for seconds, item in items:
        lightest = loads.index(min(loads))
        shards[lightest].append(item)
        loads[lightest] += seconds
    return [shard for shard in shards if shard]


def matches(test, selector):
    owner, _, pattern = selector.partition("/")
    test_class, _, name = test.partition("/")
    return test_class == owner and (not pattern or re.search(pattern, name) is not None)


def affected(changed, tests, test_files):
    """(everything, the selected tests, why): what the changed files can affect. `test_files` maps a changed UI test
    file that still exists to the classes it declares."""
    selected, reasons = set(), []
    for path in changed:
        if path.endswith(".md") or path.startswith(NO_UI):
            continue
        if path.startswith(FOUNDATIONS):
            return True, set(tests), [f"{path}: a foundation"]
        if path.startswith("Tests/AtelierUITests/"):
            owners = test_files.get(path, set())
            selected |= {t for t in tests if t.split("/")[0] in owners}
            reasons.append(f"{path}: its own tests")
            continue
        area = next((a for a in AREAS if path.startswith(a[1])), None)
        if area is None:
            return True, set(tests), [f"{path}: no area knows it"]
        selected |= {t for t in tests if any(matches(t, s) for s in area[2])}
        reasons.append(f"{path}: {area[0]}")
    return False, selected, reasons


def git(*args):
    return subprocess.run(["git", "-C", str(ROOT), *args], check=True, capture_output=True, text=True).stdout


def changed_files():
    """The files changed since this branch left main, committed or not, untracked ones too. ATELIER_TEST_CHANGED
    (paths separated by spaces) stands in for them, to try a selection without changing anything."""
    if os.environ.get("ATELIER_TEST_CHANGED"):
        return sorted(os.environ["ATELIER_TEST_CHANGED"].split())
    base_ref = "main"
    try:
        git("rev-parse", "--verify", "-q", "main")
    except subprocess.CalledProcessError:
        base_ref = "origin/main"
    base = git("merge-base", "HEAD", base_ref).strip()
    files = set(git("diff", "--name-only", base).split())
    files |= set(git("ls-files", "--others", "--exclude-standard").split())
    return sorted(files)


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    plan_parser = sub.add_parser("plan")
    plan_parser.add_argument("--simulators", type=int, required=True)
    plan_parser.add_argument("--mode", choices=["all", "ui", "affected"], required=True)
    for command in ("durations", "learn", "summary"):
        sub.add_parser(command).add_argument("bundle")
    args = parser.parse_args()

    if args.command == "durations":
        found = durations_from(bundle_json("tests", "--path", args.bundle))
        save_durations(DURATIONS, found)
        print(f"{len(found)} durations in {DURATIONS.relative_to(ROOT)}", file=sys.stderr)
        return
    if args.command == "learn":
        cache = cache_path()
        save_durations(cache, learned(load_durations(cache), bundle_json("tests", "--path", args.bundle)))
        return
    if args.command == "summary":
        summary = bundle_json("summary", "--path", args.bundle)
        print(f"{summary.get('result')}: {summary.get('passedTests')} passed, {summary.get('failedTests')} failed, "
              f"{summary.get('skippedTests')} skipped of {summary.get('totalTestCount')}", file=sys.stderr)
        for failure in summary.get("testFailures", []):
            name = failure.get("testIdentifierString") or failure.get("testName")
            print(f"  FAIL {name}: {(failure.get('failureText') or '')[:300]}", file=sys.stderr)
        return

    tests = read_tests()
    durations = known_durations()
    if args.mode == "affected":
        changed = changed_files()
        test_files = {p: classes_in(ROOT / p) for p in changed
                      if p.startswith("Tests/AtelierUITests/") and p.endswith(".swift") and (ROOT / p).exists()}
        everything, selected, reasons = affected(changed, tests, test_files)
        for reason in reasons:
            print(f"  {reason}", file=sys.stderr)
        tests = sorted(selected)
        print(f"Affected: {'every UI test' if everything else f'{len(tests)} UI tests'} "
              f"({len(changed)} changed files)", file=sys.stderr)
    shards = plan(tests, args.simulators, durations, unit=args.mode != "ui")
    total = sum(duration_of(t, durations) for t in tests)
    if tests:
        print(f"{len(tests)} UI tests on {len(shards)} simulator(s), about {total / 60 / len(shards):.0f} min each",
              file=sys.stderr)
    for shard in shards:
        print(" ".join(f"-only-testing:{item}" for item in shard))


if __name__ == "__main__":
    main()
