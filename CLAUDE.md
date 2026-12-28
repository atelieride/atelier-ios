# CLAUDE.md

Atelier for iPhone: a SwiftUI app (iOS 18+, Swift 6) that pairs with Atelier on a Mac and shows its projects and
sessions, opens their terminals and starts new ones. Both sides dial out to a relay (the `atelier-relay` repository)
that forwards end-to-end encrypted bytes it cannot read. The wire contract is [docs/protocol.md](docs/protocol.md), a
copy of the relay's: change it there first, then here and in Atelier. Why things are built this way:
[docs/design.md](docs/design.md). `README.md` is the public front page (images from the App Store listing in
`docs/images/`); the release manual is [docs/releasing.md](docs/releasing.md).

## Working rules

- **English everywhere:** code, identifiers, comments, test names, commit messages, UI strings.
- **A failing test first**, for every change. Screens are proven with a UI test against the fake host and a screenshot
  you actually look at (`scripts/screenshots.sh`).
- **Four shared test simulators:** "Atelier Test" … "Atelier Test 4" (iPhone 17 Pros; the scripts create them on
  first use). Every script claims a free one (`scripts/simulators.sh`: a lock in the git common dir, shared by every
  worktree) and frees it when it ends; with all busy it waits by itself. `scripts/test.sh` then takes up to two more
  that are free and shares its tests out across them. Never two runs from one worktree (they share its `build/`). Run
  tests only through the scripts, never a bare `xcodebuild test` (it takes no lock). Never boot, erase or install on
  any other simulator, nor on a connected device outside `try-local.sh --device`, `motion-perf.sh --device` and
  `device-test.sh`: they belong to other work.
- **Test what the change can affect while iterating, everything once before merging:** `scripts/test.sh affected`
  (the unit tests and the UI tests of the areas the branch touched, `scripts/ui_tests.py`) or the tests by name
  (`-only-testing:`); the full `scripts/test.sh` before a merge into main. A new source folder or UI test class gets
  its line in `AREAS` (`scripts/ui_tests.py`): a file no area owns makes `affected` run every UI test.
- **Silent tests** (a simulator plays its sounds through the Mac's speakers): test pushes carry no `sound`, keyboard
  clicks go off before anything types, the live relay runs with blank APNs credentials (`wrangler dev --var` beats
  `.dev.vars`), and since the notification permission survives until the app is removed, `push-check.sh` removes it.
- **Secrets stay on the device:** keys in the Keychain (`WhenUnlockedThisDeviceOnly`, never synced; push keys
  `AfterFirstUnlockThisDeviceOnly` in the App Group (`SharedGroup`, `group.dev.useatelier.ios` by default), so the
  extension reads them while the phone is locked), no terminal content or keys in logs, the ATS exception for local
  networking and the fake host's launch arguments only in Debug builds. The fake host itself ships as the demo ("Try
  without a computer", `App/Sources/Demo/`): its own model, lock and router beside the real app's, everything in
  memory, never a widget, icon or notification fed from it, reached only from the welcome.
- **The repository is public:** `scripts/public-check.sh` refuses a commit with an email that isn't a GitHub noreply
  address, a message that links claude.ai (the `Claude-Session` trailer: leave it out), or a file under
  `docs/superpowers/` (specs and plans: git-ignored working notes, never referred to from tracked files). It runs as
  the pre-push hook (`scripts/bootstrap.sh` installs it, `scripts/public-check.sh --install` in a clone made
  otherwise) and on GitHub for every push. Never push around it (`--no-verify`).
- **The Mac side is never yours to touch:** the live scripts start their own Atelier from source with a temporary
  home and a fresh project; `live-e2e.sh` runs the e2e stand-in for Claude Code, `try-local.sh` the real one on the
  default account (`--fake-claude` for the stand-in). That Atelier's test environment points the real relay address
  at a closed port, so nothing reaches `relay.useatelier.dev` by accident; only `try-local.sh --relay` lifts it.
- **Builds and their names:** Debug installs as "Atelier Local" (`AppIconLocal`), Release as "Atelier Dev"
  (`AppIconDev`), the TestFlight app; same bundle id, so on a phone one replaces the other. Store is the App Store
  app "Atelier" (`AppIcon`): Release's code under its own App IDs and App Group (`Config/Store.xcconfig`,
  `dev.useatelier.app`), beside the other two (`testflight.sh --store`). `scripts/icon-badge.py` draws the variants. Each build's primary icon is Aurora's;
  the other seven themes' icons ship as alternates `<primary>-<theme id>`
  (`ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`), drawn by `scripts/theme_icons.py`; `testflight.sh` checks
  Release and Store ship exactly those, `scripts/tests/test_theme_icons.py` that `project.yml` names them.
- **Branches (owner's model, 2026-12-09):** `main` is where work lands (feature branches and worktrees merge into it);
  `origin/dev` is what Atelier Dev (TestFlight) has, `origin/prod` what the App Store app has. Never commit on `dev` or
  `prod`: `testflight.sh` moves `dev` to each Atelier Dev upload and `prod` to each `--store` upload (fast-forward
  only), and `--store` uploads only a commit `origin/dev` already has, so the App Store gets what testers had first. A
  store fix that can't wait for the rest of `main` is the owner's call (`ATELIER_STORE_FROM_ANY_COMMIT=1`).
- **Uploads only when the owner asks:** `scripts/testflight.sh` uploads to App Store Connect. With the team's API key
  (`~/.appstoreconnect/`, docs/releasing.md "TestFlight", since 2026-11-24) Claude runs it itself; without the key it
  needs the owner's Apple Account session in Xcode, so the owner runs it (`! scripts/testflight.sh` in the session).
  `--archive-only` asks nothing of the account.
- **Release notes per upload:** `CHANGELOG.md` is the app's "What's new"; each TestFlight upload gets its own
  `## <build>` section as the last commit (`testflight.sh` checks it). The notes are only the app's: TestFlight's own
  "What to Test" stays empty, never set by hand or through the API. A change whose computer side isn't in an Atelier
  release starts with `[Atelier > <last release>]`; raise it if a release ships without that change.

## Layout

| Part | Where | Notes |
|---|---|---|
| Core | `Sources/AtelierCore/` | No UI: pairing codes and PBKDF2 (`Pairing/`), Noise XX / XXpsk3 on CryptoKit (`Noise/`), framing and fragments (`Channel/`), the app messages (`Protocol/`), the relay socket (`Relay/`), one computer's link (`Link/`), the conversation's pure Markdown parser (`Conversation/`; its stream is in `Store/`), Keychain stores (`Store/`), the in-app fake host (`Fake/`): the demo's made-up computer in every build, the tests' through Debug launch arguments. |
| Demo | `App/Sources/Demo/` | "Try without a computer" (`DemoSession`, `DemoBar`) and the welcome's "New to Atelier?" card: the demo, and Atelier on the site (`AtelierSite`: the home page, the download link to send to a computer; never the donations page). |
| App | `App/Sources/` | SwiftUI screens: Welcome and pairing, sessions, terminal (SwiftTerm), settings; Aurora theme. |
| Look | `Sources/AtelierCore/Look/`, `App/Sources/Theme/` | The computer's look (protocol §6.1 `look`, kept per computer in `LookCache`) and the phone's own (Settings › Appearance), resolved into palettes (`EffectiveLook`); the app wears it through `LiveLook`, which every Aurora token reads, and `LookFeed` keeps it in step with the model. |
| Motion, core | `Sources/AtelierCore/Motion/` | No UI: the launch's timeline (`LaunchTimeline`), the mark's geometry, the spark's arc and the selector's stretch (`MotionMath.swift`), the cue book (which rows owe a state cue, `CueBook`), and whether a change was seen as it happened (`LiveChanges`). |
| Motion, app | `App/Sources/Motion/` | The curves and the scale every duration goes through (`Motion.swift`), the Reduce Motion gate (`\.motionReduced`: opacity only), the Debug probes (`MotionProbe.swift`), the signposts (`MotionSignposts.swift`, one `MotionInterval` per moment under way), and each moment's views: the launch, entering a session, a new session's spark, state cues, sheets in depth, the split column, the selector. |
| Notifications | `Extensions/Notifications/` | The notification service extension: opens what a computer sealed for this device (protocol §7). Links AtelierCore, embedded once in the app. |
| Widgets | `Extensions/Widgets/` | The widget extension (`AtelierWidgets`): widgets, Lock Screen widgets, controls, the intents and App Shortcuts. Links AtelierCore (`Widgets/`: the snapshot the app writes into the App Group, links, the feed), embedded once. `Shared/` holds the views, fixtures and intents and is compiled into the app too, for the Debug gallery `App/Sources/Debug/WidgetGallery.swift` (`-WidgetGallery YES`, one widget alone with `-WidgetGallerySection <name>`), which the UI tests screenshot. |
| Config | `Config/` | `Base.xcconfig` (the bundle id every target's starts with, `ATELIER_BUNDLE_ID`, and the App Group, `ATELIER_APP_GROUP`, which the entitlements and each bundle's Info.plist name), `Store.xcconfig` (the App Store app's, set after Local), the git-ignored `Local.xcconfig` (the signing team; another team's own ids, for device builds only), the app's and the extensions' entitlements (push, the App Group). |
| Tests | `Tests/` | `AtelierCoreTests` (Swift Testing), `AtelierUITests` (XCTest against the fake host; `AtelierLiveTests` only through `scripts/live-e2e.sh`, `PushCheckTests` only through `scripts/push-check.sh`), `Fixtures/` (test vectors). |
| Scripts | `scripts/` | The commands below, and `seal-push.swift`: seals a notice as a computer does and prints the APNs payload, without a sound, for `push-check.sh`'s `simctl push`. |
| Project | `project.yml` | XcodeGen. `Atelier.xcodeproj` and the Debug Info.plist are generated and committed (`scripts/generate.sh`); edit `project.yml`, never the project. |

## Commands

```sh
scripts/bootstrap.sh          # pinned XcodeGen into .tools/ (checksum-verified), then the project
scripts/generate.sh           # the project again after a project.yml change
scripts/public-check.sh       # what must stay out of a public repository, in every commit HEAD reaches (or the
                              # commits named, as for git rev-list); --install: this clone's pre-push hook
scripts/test.sh               # unit + UI tests shared out across up to 3 free test simulators (~20 min; all | ui |
                              # affected | unit; -only-testing:… runs those on one simulator; extra args go to
                              # xcodebuild; ATELIER_TEST_SIMULATORS caps the simulators; logs in build/Shards-<time>/)
scripts/ui_tests.py           # which UI tests a change affects and how they are shared out (plan, durations
                              # <xcresult> refreshes Tests/AtelierUITests/durations.tsv); its tests:
                              # python3 -I -m unittest discover -s scripts/tests
scripts/screenshots.sh        # the UI tests' screenshots into .scratch/screens/
scripts/fake-look.sh          # Sources/AtelierCore/Fake/FakeLook.swift from Tests/Fixtures/remote-look-vectors.json
                              # (copied from Atelier's tests/fixtures), the look the fake host sends
python3 scripts/theme_icons.py   # every theme's app icon (plain, DEV, LOCAL, the Settings previews) from one template;
                              # needs Pillow and rsvg-convert
scripts/push-check.sh         # a sealed push on a simulator, then a tap opens its session (--answer: the pressed
                              # banner's Allow opens that request's confirmation)
scripts/live-e2e.sh           # real relay + real hidden Atelier + this app, end to end (--link, --no-build)
scripts/try-local.sh          # the same pieces to try by hand, Atelier visible, Claude sessions on your real
                              # Claude Code (--lan, --hidden, --fake-claude, --device <UDID or name>,
                              # --relay https://relay.useatelier.dev: the live relay, phone on any network)
scripts/testflight.sh         # Release "Atelier Dev": archive, check, upload to TestFlight (docs/releasing.md
                              # "TestFlight"; --archive-only: nothing leaves this Mac; --check <archive>)
scripts/motion-perf.sh        # the motion's hitches per moment on your iPhone, and the list's scroll at rest, a table
                              # against the bar (< 5 ms/s): --device <UDID or name> [--baseline main]; --simulator
                              # checks the script and tests, --results <xcresult> prints the table again, --dry-run
                              # says what it would do
scripts/device-test.sh        # the unit and UI tests on your iPhone, on the cable: <UDID or name> [unit | ui | all |
                              # -only-testing:<test>…] [--dry-run]; results in build/device-tests/
```

The live scripts find `../atelier-relay` by themselves (`RELAY_DIR` overrides it) and run Atelier's current
`origin/main`: they fetch `origin` in `../atelier` (no prompt, a time limit, the last fetched one when offline) and
keep their own clone of it (`git clone --local`) in `.scratch/live-atelier` as a cache: moved to the new `origin/main`
each run (`live-e2e.sh --no-build` keeps the commit it built), `npm ci` only when `package-lock.json` or Node changed,
cloned again when broken. Deleting that folder frees it all: nothing is registered in `../atelier`, the owner's
checkout, whose branch, working tree and worktrees are never touched. `ATELIER_DIR` runs another checkout instead (an
Atelier branch not merged yet). They stop everything they started on exit or Ctrl+C, and leave screenshots in
`.scratch/live/`.
`try-local.sh --device` (implies `--lan`) builds for a real iPhone signed for the team in `Config/Local.xcconfig`
(copy the example, set `DEVELOPMENT_TEAM`; a team other than the one that registered `dev.useatelier.ios` also sets
its own bundle id and App Group there, for device builds only), installs and opens it with `devicectl`, and leaves it
there on Ctrl+C.
`motion-perf.sh --device` is the second way onto a device: the Debug app compiled with `-O` (the fake host stays, the
numbers are realistic) and its UI test runner, through `xcodebuild test-without-building` on that device alone (a name
is turned into that one iPhone's UDID with `devicectl list devices`, and refused if two share it); with
`--baseline <ref>` it measures that ref first in a temporary worktree (`.scratch/motion-perf-baseline`, removed at
the end). These two, `device-test.sh` (next) and `testflight.sh`'s full run are the only places that pass
`-allowProvisioningUpdates`: the first device build registered the App IDs, the App Group and the iPhone on that
team's account, the first upload the App Store profiles; `motion-perf.sh` and `device-test.sh` need them for the UI
test runner's own App ID and profile.
`device-test.sh` is the third: the Debug app with its unit tests and its UI test runner, signed for that team and
installed on the named iPhone alone, for a Mac without the iOS simulator runtime and for what only a device has (the
microphone's routes, voice processing, the phone locked). It runs the unit tests, the UI tests or both, or the tests
named, and leaves "Atelier Local" there. The iPhone stays on the cable, unlocked and awake for the whole run; the UI
tests also need Settings › Developer › Enable UI Automation.

## Pitfalls we already hit

- Command-line builds need `-skipPackagePluginValidation -skipMacroValidation` (SwiftTerm), and tests run with
  `-parallel-testing-enabled NO`: Xcode's parallel runs clone the simulator and split by class (`MotionUITests` alone
  is half the suite). `scripts/test.sh` shares tests out by method instead: `build-for-testing` once, then one
  `test-without-building -xctestrun` per simulator, each with its own `-derivedDataPath`, the bundles merged with
  `xcresulttool merge`.
- A UI test that hangs (every query timing out on a loaded Mac) can take the runner down: the run ends with `Timed
  out while preparing execution worker` and the tests after it never run, so the result's count is short of the "N
  UI tests" the run announced. Rerun the missing ones by name; from zsh,
  `scripts/test.sh $(sed 's/^/-only-testing:/' list.txt)`, since a plain `$args` stays one argument there.
- On a loaded Mac a full run on three simulators can fail ten or so timing-bound UI tests that pass alone (seen
  2026-12-10: a toast gone before it was read, `testFlickGlidesFullScreenClaude`,
  `testARetapMidGlideLeavesFromWhereThePillIs`, `testARowChangingSectionFadesInAtItsNewPlace`,
  `testTheSplitTerminalRisesAtOnce`): rerun the failed ones by name before looking for a bug, and look only at those
  that fail again.
- Xcode 27 has no Simulator.app; Device Hub replaced it.
- Keys docked at the bottom with no keyboard (an input accessory with no text field focused) take no touches on iOS
  27, XCUITest finds no hit point for them, and `UIPasteControl` draws nothing there: keys shown without the keyboard
  live in the app's own window (`DockedKeys`), and `TerminalAccessoryBar` is a plain `UIView`, not a `UIInputView`.
  `UIPasteControl` also draws nothing when it gets too narrow (ten keys on a phone need tight gaps).
- App Intent titles, descriptions and phrases can't name an Apple product ("Mac", "iPhone", "Siri"…): App Store
  Connect refuses the build only after the upload (ITMS-90626, "Upload succeeded" and then nothing in TestFlight).
  Say "computer"; `testflight.sh`'s check reads the compiled App Intents metadata for them.
- `xcodebuild test-without-building` passes environment variables to UI tests only with the `TEST_RUNNER_` prefix.
- A skipped test still exits 0: a live run checks the result bundle that its test really ran and passed.
- CryptoKit traps on a `Data` slice whose `startIndex` isn't 0: hand it zero-based copies.
- Keep `AtelierTerminalView` non-opaque: SwiftTerm clears each frame to transparent, and an opaque view paints that
  black.
- SwiftTerm turns a one-finger drag over a program that tracks the mouse (full-screen Claude Code) into wheel notches
  that stop dead with the finger. `ProgramScroll` takes that drag instead, with a list's glide; SwiftTerm's own pan
  waits for it, found as the only pan limited to one touch. A SwiftTerm update can change that:
  `testFlickGlidesFullScreenClaude` catches it (`-FakeHostFullScreenClaude YES` draws the fake Claude full screen).
- The terminal caret is steady: with a blinking one the app never goes idle and XCTest waits 60 s per keystroke.
- Fake-host markers the UI tests type or search for contain no I, L or O: they normalise to 1 and 0.
- The core's `Layout` type clashes with SwiftUI's: write `AtelierCore.Layout` in the app.
- List rows are lazy: a UI test scrolls to a row (`scrollTo`) and waits for the list to stop before tapping it; a row
  past the screen's edge doesn't exist for the test, so give rows an identifier rather than searching for their text.
- A `Label` reads as its icon's name ("Info", "Warning") in UI tests: give it `.accessibilityElement(children: .ignore)`
  and its text as the label.
- An `Image(systemName:)` carries its symbol's name as its accessibility identifier, even with `accessibilityHidden`: a
  symbol named like a screen's identifier (`terminal`) passes for that screen in UI tests. Pick another symbol.
- A `TimelineView` that must redraw at a given moment (a wake-up, a limit's reset) uses `MomentsSchedule`
  (`RowParts.swift`): a steady tick plus the moments. `.explicit([future])` renders with the future date at once, and a
  short custom list of dates didn't fire its last entry in a list row.
- `return` followed by an expression on the next line returns that expression: a deliberate break of a `Void` function
  (to watch a test fail) needs `if true { return }`.
- The app lock's UI tests switch it with launch arguments: `-FakeHostAppLock`, `-FakeAuthentication`,
  `-AppLockRelockAfter`.
- A `fullScreenCover` is presented above the root's overlays, so the lock and the app switcher's cover drawn there
  don't hide it: a cover that stays up for long (voice mode's `VoiceScreen`) wears `.lockCovers()` itself
  (`AppLock.swift`; `testTheLockCoversTheVoice`). A sheet presented from beneath such a cover (an answer link) works on
  iOS 27.2: SwiftUI takes the cover down for the sheet and brings it back after.
- Every bundle whose executable calls a required-reason API carries its own `PrivacyInfo.xcprivacy` (the app, for
  SwiftTerm's `fstat` too; AtelierCore.framework): uploads without one are refused. For a new target, check `nm -u` and
  `otool -s __TEXT __objc_methname` on its binary.
- A Debug build keeps the app's code in `Atelier.debug.dylib` (previews), beside a stub `Atelier`.
- `Config/Local.xcconfig` and `.tools/` are git-ignored: a new worktree needs copies.
- Under `set -euo pipefail`, `x=$(cmd | sed …)` ends the script silently when `cmd` fails: add `|| true`.
  A variable right before a non-ASCII character (`$runtime…`) is braced (`${runtime}…`): in a UTF-8 locale bash
  reads those bytes as part of the name, unbound under `-u`.
  `strings f | grep -q` can fail on SIGPIPE: grep a process substitution instead. `plutil -extract <dict> raw` fails as
  if the key were missing: use `xml1`.
- Alert text fields drop accessibility identifiers (`app.alerts.textFields`), and an identifier on a container
  overrides its children's.
- Async notification-center delegate callbacks crash on a tap: use the completion-handler forms, answered on the main
  thread.
- `simctl push` skips the notification service extension: its banner keeps the relay's generic text.
- `XCUIApplication.open(_:)` relaunches the app, which drops an unlock: a link into the running app goes through
  `XCUIDevice.shared.system.open(_:)`.
- Debug-only switches for the link and widget tests (`LaunchOptions`, `App/Sources/App/AppServices.swift`):
  `-OpenLinkAtLaunch <url>`, `-NotificationActionAtLaunch allow|deny|open` (the fake world's permission notice, as the
  extension leaves it, acted on), `-LinkWaitSeconds <n>` (the 15 s wait for the connection), `-FakeHostUnreachable YES` (a host
  that never answers), `-FakeAuthenticationFails YES` (Face ID that fails), `-RunStartSessionIntent <project id>` (the Start
  a session intent, run in the app), `-WidgetGallery`, `-WidgetGallerySection`.
- `AccessoryWidgetBackground` and `.containerBackground(for: .widget)` draw nothing inside the app: the gallery draws
  stand-ins (`Aurora.lockPanel`, `\.widgetGallery`).
- SwiftUI keeps redacted (`.privacySensitive()`) text readable to accessibility: a UI test can't see it hidden, only
  a screenshot proves redaction.
- A widget can't ask for Face ID: Allow and Deny open the app on a confirmation, and the answer goes through it. An
  intent that opens the app never acts in `perform()`: it hands an `AtelierLink` to `LinkInbox.shared`, which the app
  follows like a widget's tap.
- `simctl push` never runs the notification extension, so the widget patch from notices is checked only on a device
  (docs/design.md "Checked on a device").
- A SwiftUI `Link` is a `link` to XCUITest (`element.links["Allow"]`), not a button.
- A `.position`ed child outside its parent (a glow ellipse) widens the accessibility frame of the container around
  it: `.clipped()` keeps it true.
- Dynamic Type in a UI test: the launch argument `-UIPreferredContentSizeCategoryName
  UICTContentSizeCategoryAccessibilityXXXL`, never the shared simulator's setting.
- The simulators run in Italian, so system alerts are in Italian, and a number interpolated into a SwiftUI string
  (`Text`, `accessibilityLabel`) is formatted for Italian: 1240 reads "1.240". UI tests match the words around a
  number, never a grouped one.
- A simulator gets a real APNs token, so the live check registers for pushes for real.
- `Tests/Fixtures/` holds vectors from elsewhere: the Noise test vectors (cacophony, AESGCM) and Atelier's interop
  vectors (`remote-interop-vectors.json`, from Atelier's `src/main/remote/interop-vectors.test.ts`). Never edit them
  by hand: a mismatch means one side is wrong. A file added there is bundled without regenerating the project.
- Debug-only switches for the motion's tests (`LaunchOptions`): `-LaunchAnimation YES|NO` (this launch only; UI tests
  pass `NO` unless they are about the launch), `-MotionScale <x>` (every duration), `-ReduceMotion YES`,
  `-ExposeMotion YES` (the probes), `-ForceSplit YES` (side by side on a phone in landscape), and for the fake host
  `-FakeHostConnectDelay <ms>`, `-FakeHostUsageLag <ms>`, `-FakeHostCreatedStateLag <ms>`, `-FakeHostScript states`
  with `-FakeHostScriptDelay <ms>` and `-FakeHostScriptSignal <name>`; `-LaunchPlacementLag <ms>` tells every part of
  the landing late. `-FakeHostCreateSignal <name>` holds `created` itself until the test posts that Darwin
  notification (a computer slow to start a session: the test goes where it wants first, checks it got there, then
  posts), and posts `<name>.held` as it holds one: a link's create shows nothing while it is out, so a test waits for
  that (`XCTDarwinNotificationExpectation`; `FakeHostTests.HeldCreate` in unit tests) before going elsewhere.
  `-FakeHostCreatedStateLag` delays only the state after it.
- Debug-only switches for the new session's tests (`LaunchOptions`): `-FakeHostWorkFiveHour <pct>` (the Work
  account's 5-hour use, 82 by default; 90 or more is near its limit), `-FakeHostOneAccount YES` (one Claude account),
  `-FakeHostRefusesCreate YES` (every new session refused: "The project's folder is missing.").
- Motion probes are accessibility elements `motion-<name>` (`.motionProbe`), there only in Debug with `-ExposeMotion
  YES`: what a test reads of an animation (its moment under way, a signpost interval open, a breath's number as the
  animation draws it). A full-size probe over something people tap misdirects XCTest's taps (a phone on its side): such
  a probe is one point in a corner (`.cornerProbe`).
- Claude sessions open their conversation: UI tests of a Claude session's terminal (and the motion tests) launch with
  `-FakeHostOldAtelier YES` (a computer older than conversations). Debug-only switches for the conversation's tests:
  `-FakeHostProbe YES` exposes what the fake host received (`fake-host-probe`: `FakeHostLog.summary`, `· unfollow N`;
  `answer N` counts inputs that were only the terminal's own answers; under `-FakeHostFullScreenClaude YES` the
  snapshot turns focus reporting on, as full-screen Claude Code does),
  `-FakeHostClaudeLag <ms>` slows the fake Claude, `-FakeHostPromptSignal <name>` makes a fake prompt's steps wait for
  that Darwin notification (each post lets the next go: the entry, then the reply), `-FakeHostStartOverSignal <name>`
  replaces s-refactor's followed conversation with another once posted, as `/clear` does, and `-FakeHostScript
  daylight` (started by `-FakeHostScriptSignal` like `states`) turns the computer to Daylight while the phone shows it.
- `-ClaudeSessionStyle` seeds the style: a launch argument named like a defaults key shadows every write to it.
- The conversation list is a collection view: find it as `app.collectionViews["conversation-list"]`, never
  `firstMatch` (the sessions list stays in the hierarchy). Reach an entry with `scrollToEntry` (the sessions list's
  `scrollTo` swipes the wrong list); entries are `entry-<n>`, a tool row's detail `entry-<n>-detail`, a code block
  `entry-<n>-code-<i>` with a Debug-only `…-end` marker at the end of its widest line.
- In UI tests, place conversation rows against `conversation-list`'s frame, never the window: the bottom stack
  (notices, the background pill, the composer) changes height with the session.
- XCUITest's `swipeUp/Down` on a list that runs under the navigation bar can start on the bar, which takes the touch:
  once the list is short, its swipes do nothing. Drag or flick from coordinates below the bar (`dragConversation`,
  `flickConversationDown`), and count a row as visible only below the bar: `isHittable` of a row under it fails the
  test.
- The dialog card is the conversation list's last row (`CardCell`): a UI test reaches its options by dragging the
  conversation (`reachInCard`). Only over a state view (no conversation yet, a new session's folder trust) does it
  stand at the bottom, scrolling inside itself (`dialog-card-scroll`).
- An older conversation page is asked 600 pt before the top (`olderReach`), so it usually arrives before the reader
  reaches the oldest row: a test of the reader's place across a prepend watches the whole scroll, not only a frame
  noted at the end.
- Conversation cells (`UIHostingConfiguration`): `.margins(.all, 0)` and `.minSize(width: 0, height: 0)` (rows set
  their own spacing), and `.id(rowID)` on the root view so a reused cell never carries another row's SwiftUI state.
  What a row must keep across reuse (unfolded, a card's plan shown whole) lives in `ConversationViewState`, read in
  the view's body: a `Binding(get:set:)` over it, handed through the environment into the cell, didn't redraw it.
- A cache of styled text (`Text`/`AttributedString` with colours, e.g. `MarkdownCache`) keeps the theme it was made
  in: check it against the palette worn (`LiveLook.shared.look.palette`). SwiftUI cells in a `UIHostingConfiguration`
  follow `LiveLook` by themselves.
- A custom `Layout` that returns `min(own, proposal.height)` is as flexible as a `List` beside it in a `VStack`, which
  then splits the height between them: a view that must keep its own height (up to a cap) ignores the proposed height.
- A NavigationStack screen covered by a push gets `onDisappear` (and `onAppear` when uncovered), but a covered screen
  removed with the whole stack gets nothing: whoever removes it releases what it holds. In a window hosted by the unit
  tests covered screens never disappear: test that path with a UI test.
- A NavigationStack path value changed in place (`[.session(a)]` → `[.session(b)]`) reuses the destination view: no
  `onDisappear`, no fresh `@State`. Give the destination `.id(…)` of the value.
- Open Terminal pushes nothing: `SessionScreen` draws the live terminal in the conversation's place
  (`SessionRoute.showsLiveTerminal`), so the back arrow and the edge swipe leave the session and ··· › Back to Chat
  swaps back. What must outlive the dropped conversation view (its stream, the composer's draft and refusal, the
  unfolded rows) is `SessionScreen` state; the choice is latched per screen (`SessionRoute.chosenTerminal`), so a
  screen being popped never flips back to the conversation. Each Open Terminal is a new `TerminalScreen`, so a new
  fitted attach.
- SwiftTerm sends the terminal's own answers to its program through the same delegate `send` as typing: a focus report
  as soon as a screen turns DECSET 1004 on (full-screen Claude Code does, and so do atelierd's snapshots of it) and on
  every become/resign first responder, plus cursor, device and mode reports. `TerminalReply.only` tells them apart:
  they never take the size, and stay on the phone while it only looks. Atelier takes the size on `input` only when it
  types something, so a key that takes the size sends `resize` first (protocol §6.3).
- Conversation rows that measure smaller than their 64 pt estimate while the list goes to its bottom make UIKit
  animate the offset back into the content, and that animation outlives the placing (a plain `contentOffset` write
  doesn't stop it): `ListView` takes animated scrolls without animation until placed. Check a list's bottom with
  `assertAtTheVeryBottom` (a midpoint check misses it), at `UICTContentSizeCategoryXS` too, where rows come out
  smallest.
- A compaction shows only as the session's detail being exactly `Session.compactingDetail` (Atelier's fixed word; the
  session is often idle): whatever asks whether Claude works (the working row, the missing-prompt countdown) checks
  `Session.compacting` too. Claude Code writes the compact boundary before its `/compact`; `ConversationRows.asTyped`
  shows them the other way round, and entry numbers never move.
- Streams (`TerminalStream`, `ConversationStream`) hold their `ComputerConnection` weakly: a unit test that binds the
  connection to `_` loses it at once and the link's events stop. Keep it in a named local or a struct.
- A conversation's dialog reads only while its stream is live: a Core test delivers the stream's page before it waits
  for a `dialog` read.
- The fake host speaks conversations (`FakeConversation.swift`); `FakeHost.Options.conversations = false` makes it an
  Atelier older than them. A host message delivered in the same turn as an `ok` still reaches the phone after the
  awaiting request resumed (the link loop hops off the main actor between events): test such ordering by duration, not
  by the next turn.
- The live check's Open Terminal step never taps Fit to iPhone: it takes the computer's size.
- A Swift Testing `@Test` name must be a single string literal: `"a" + "b"` doesn't compile.
- A `List` cell's outermost modifiers don't animate: the row pops into place, so a whole row's rise sits one level in
  (`listRowRise`). `List` doesn't animate a row's move to another section either (the row fades in from a view of its
  own), and `matchedGeometryEffect` doesn't cross its cells (beside the terminal one pill flies over the list).
- XCTest hands a launched app over 2 to 17 s after its first frame: launch tests run slowed (`-MotionScale`), and state
  tests start the fake host's script themselves once they have the screen they watch (`-FakeHostScriptSignal`, then
  `notify_post` from the test: it reaches the app on the simulator), never timed from the first state.
- XCTest's queries made mid-animation wait for it and cost the app frames: slow-motion shots are timed from the action
  with nothing queried in between. A probe that comes and goes is read from one snapshot (`seenNow`/`framesNow` in
  `MotionUITests`): "exists, then frame" can straddle its end. A read takes about a second under load, so time by what
  the reads find, never by how long they take; count an animation's beats in the app (a probe whose value the
  animation itself sets), not by timing a probe; and check a timed precondition on the app side after the action (a
  probe still there after the tap), so a late action fails instead of passing for want of anything to test.
- A snapshot gives an element inside a list cell's content the cell's frame (an element in a row background comes back
  exact), and while a row's other parts are hidden (the launch's rise) even a query can answer with the cell: read
  such a frame by query once every part shows.
- A screenshot's pixels over a list row are read inside its margins (`frame.insetBy(dx: 16, dy: 0)`): after a swipe the
  scroll indicator still shows over the cell's trailing edge, and a hidden row reads as a bright one.
- `scripts/test.sh -only-testing:…` runs those tests only; `unit` or `ui` first runs the whole target, whatever follows
  (`ui` adds `-only-testing:AtelierUITests`, which xcodebuild unions with any other `-only-testing`): a
  focused run is `scripts/test.sh -only-testing:AtelierUITests/<Class>/<test>`, without `ui`.
- An animator's content closure (`phaseAnimator`, `keyframeAnimator`) runs off the main actor: a `View` helper called
  there is `nonisolated` (`reportsBreath`).
- In a toolbar (iOS 26) a plain `Color` fill comes out lighter, +31 on each channel; a gradient keeps the exact color,
  so the sessions' "+" fills with a one-color `LinearGradient`. A UI test reading a toolbar item's pixels sees the
  lightened color. The glass behind toolbar items is about `lineStrong`: a stroke or fill in that grey vanishes there
  (the context ring's empty part did, so a 12% ring looked switched off); tint it, and check it against the glass
  from a screenshot (`ringTrackContrast`, `ScreenPixels`).
- Aurora's tokens are live (`LiveLook`): read them in a view's body or a computed property, never into a `static let`,
  which keeps the first theme for good.
- A sheet keeps the color scheme it was presented with: every sheet's root calls `.wornScheme()`, or a theme changed
  while it is open leaves its labels in the old scheme (white on a light sheet). Menu pickers keep the accent they
  were made with: `.id(themeID)` makes them again for a new theme.
- A UI test reads the background's brightness as the median of a band (`app.backgroundLevel()`), never one point: a
  line of text lands on it as soon as a list grows or shrinks.
- Debug-only switches for the look's tests (`LaunchOptions`): `-FakeHostTheme <id>` (the fake host's theme, Aurora by
  default; `none` sends no look), `-FakeHostTerminalsDark YES`, `-SteadyCaret YES` (a computer's look may ask for a
  blinking caret, which XCTest never sees idle: the live tests pass it too).
- Signpost intervals of one name share one ID: a moment begun again ends the interval before first
  (`interval?.end()`, then `MotionSignposts.interval`), or Instruments pairs the wrong ends.
- iOS confirms each alternate icon change with a notice SpringBoard shows (its OK is in `springboard.alerts`, never
  `app.alerts`), leaving the app inactive meanwhile. For a moment after its OK its fade-out still takes taps meant for
  the app, with nothing the app can observe: a UI test repeats a tap only when its effect didn't show
  (`AppIconUITests.tap(_:until:)`). The fake host leaves the icon alone unless `-AppIconFollows YES`; the icon tests
  put Aurora's back (shared simulators).
- Images from the phone: UI tests never touch the real pasteboard (a simulator can share the Mac's) nor the Photos
  picker (out of the app's process). Debug-only switches (`LaunchOptions`): `-FakeClipboardImages <n>` (a paste finds
  n fixture images and no text; the system pasteboard is then never asked), `-FakePhotoPicks <n>` ("+" adds n
  fixtures), `-FakeHostPredatesImages YES` (an Atelier older than `image` and `paste`). The edit menu's Paste is
  `app.menuItems["Paste"]` (English in the app, whatever the simulator's language).
- The composer's field is a `UITextView` (`ComposerField`): SwiftUI's `TextField` offers Paste for text only, and its
  `canPerformAction` can't be reached. `@FocusState` doesn't drive a `UIViewRepresentable`: focus goes through a
  `Binding<Bool>` both ways, written on the next turn (focus callbacks can come from inside an update). A `UITextView`
  has no placeholder of its own: an `@objc var accessibilityPlaceholderValue` on the subclass is what VoiceOver and
  XCUITest's `placeholderValue` read. Its placeholder label is seen by tests only through the probe
  `composer-placeholder` (`-ExposeMotion YES`).
- Never change the first responder inside `updateUIView`: a resign asks the hosting view for the next responder, which
  updates SwiftUI's graph from inside its own update. With background work shown above the composer that looped for
  good (the app froze on Send, main thread at 100%, `AG::Graph::print_cycle` in a sample). Do it on the next turn, as
  `ComposerField`'s and `CodeTextField`'s `resignSoon` do; `testSendWithBackgroundWorkKeepsTheAppAnswering` catches it.
- A hidden UIKit view that keeps an `accessibilityIdentifier` is still found by XCUITest: a probe on a UIKit view is
  named only while it is drawn.
- The test simulators differ in their keyboard: some show the software keyboard when a field takes the focus, some
  don't (a hardware keyboard), so a test can pass alone and fail in a shard. At the largest text sizes the software
  keyboard squeezes the composer: a layout check there must hold both ways (the field's placeholder wraps in the room
  it gets, cut short with "…" when squeezed).
- A `UIViewRepresentable`'s element leaves accessibility as soon as SwiftUI removes it (no removal transition holds
  it): a UI test reads such a field in one look (`try? field.snapshot()`), or a card taking the composer's place makes
  the next read fail.
- Atelier answers a message its strict schema refuses "This message is not one Atelier understands.", which the
  phone reads as an older Atelier: the fake host refuses `say`, `image` and `paste` the same way
  (`FakeHost.schemaProblem`), and what the phone sends is cleaned first (`DeviceMessage.sayText`).
- Swift 6 makes a `@MainActor` function type `@Sendable`: a closure that captures an `NSItemProvider` (not Sendable)
  takes it through a `nonisolated(unsafe) let` first.
- The Swift compiler crashes ("failed to produce diagnostic for expression") on a ternary choosing between an
  `@Sendable` closure and `nil` as an argument: build the optional closure in an `if` first.
- `.accessibilityIdentifier` set after `.safeAreaInset` names the inset's content too (the What's new sheet's "Got it"
  took the sheet's identifier): set it before the inset.
- Windows, workspaces and activities wear place colors 1…12 (`Palette.place`, `Palette.placeCount`), accounts person
  colors 1…8 (`Palette.person`): never index the person colors with a place color. The twelve come from the
  computer's `look` (`ws-1…12`); an older computer sends eight, and the phone fills 9…12 from Aurora's.
- On iOS 26 a `confirmationDialog` is a popover that points at the view it is attached to: attach it to the row it
  asks about (`CloseDialog` in SessionsView), never to the list or the screen, or it points at the list's middle.
- Debug-only switches for the control center's tests (`LaunchOptions`): `-FakeHostManyAccounts YES` (six accounts, one
  at its 5-hour limit), `-FakeHostNoWindows YES` (every window closed), `-AccountsUnfolded YES|NO` (how the accounts
  row starts, spelled apart from its key `controlPanelAccountsOpen`, which an argument of that name would shadow). The
  phone remembers the row across launches on the shared simulators, and a row left unfolded moves the list for the
  next test: `launch(accountsUnfolded:)` starts it folded unless a test says otherwise (nil keeps what was left).
- `.disabled` inside an element made by `.accessibilityElement(children: .ignore)` doesn't reach it: VoiceOver and
  XCUITest read it as enabled. Put `.disabled` after the accessibility modifiers (`CounterButton`).
- The state cue tests wait for the cue on the row they watch (`cuesPlaying(on:)` in `MotionUITests`), never for every
  cue probe: in slowed motion a session that starts waiting on screen breathes for many seconds (17.6 s at
  `-MotionScale 4`), and a list that grows a little brings one on screen.
- Settings › What's New shows the six newest builds (`WhatsNew.maxShown`): a UI test checks how many and which is
  open, never an older build by number, which newer notes push out.
- A `Menu(content:label:primaryAction:)` (the bar's "+", each head's "+"): a UI test's `tap()` runs the primary action,
  `press(forDuration: 1)` opens the menu. A menu item with a subtitle (a second `Text` in its label) reads as "Title,
  Subtitle" to XCUITest and VoiceOver (`app.buttons["New Session, Work"]`). `.menuOrder(.fixed)` keeps the written
  order when the menu opens upward.
- After a tap on a held menu's item, XCUITest waits about 1.5–3 s for the app to idle: a motion probe shorter than that
  is gone before the test looks. Slow the motion with `-MotionScale` instead of waiting longer
  (`testNewSessionRowFadesInWhenReduced`).
- A `ButtonStyle`'s `isPressed` doesn't reliably see a short tap on a `Menu` with a primary action: what must know a
  head "+"'s frame after the tap (where the spark leaves from) reads it while the start is under way (`PlusMenu`'s
  busy reporter, `onGeometryChange`).
- Whatever reads places outside the sidebar reads them as the sidebar does: `NewSessionContext(connection)` applies
  Atelier's Activities switch (`connection.features`) over the layouts, which can still say `activities: true` while
  Atelier has them off.
- A `UserDefaults` write each time a session opened shifted the timing of `testARetapMidGlideLeavesFromWhereThePillIs`
  (the tap during the split's selection glide came late; the cause was never found): the recent places are written only
  when the place changes. Opening a session in another place still writes during the glide: if that test goes red
  again, look there first.
- To leave a picker pushed inside a sheet, a UI test taps that picker's own bar
  (`app.navigationBars["Start in"].buttons.firstMatch`): `app.navigationBars.buttons.element(boundBy: 0)` can resolve
  to the list's bar behind the sheet.
- A hyphenated phrase that must not break ("5-hour") takes a word joiner (U+2060) after the hyphen, with the plain
  text as its accessibility label: a non-breaking hyphen (U+2011) may be missing from Instrument Sans.
- On a loaded Mac a list can take only part of a UI test's drag (it stood still as the finger set off, then followed
  the rest): `MotionUITests.launchSplit` checks the row it scrolled to is on screen and drags again for what is left
  (at most 3 times). `launchSplitAtMain` still does a single drag; give it the same loop if it goes red.
- A Claude session started on the phone waits for the computer's accounts (they come with `usage`, after the state),
  within the link's wait: a UI test that starts one before the usage uses `-FakeHostUsageLag` with `-LinkWaitSeconds`
  above it, and checks after the tap that the usage hadn't come yet.
- Debug-only switches for the changes' tests (`LaunchOptions`): `-OpenChangesAtLaunch <session id>` (the Changes sheet,
  once the state lists it), `-FakeHostChangesOlderAtelier YES` (no `changes` anywhere), `-FakeHostChangesClosed YES`
  (the window closed), `-FakeHostChangesGone <key>` (that file committed once read), `-FakeHostChangesCut YES` (a
  2000-line cut diff), `-FakeHostChangesOpening <n>` (the computer still reading for n answers),
  `-FakeHostChangesDiffFailAfter <n>`, `-FakeHostAwaySignal <name>` (each post sends the fake computer away or back).
- The app's own `DiffLine` (ConversationRows) shadows AtelierCore's: write `AtelierCore.DiffLine` in the app, as for
  `Layout`. A file-private type still clashes with an internal one of the same name elsewhere in the module
  (`ChangeRow` in WhatsNewSheet): check names before adding views.
- A nested `ForEach` (a head, then a `ForEach` of lines per item) inside a `LazyVStack` left an item's lines undrawn
  under its head: flatten into one `ForEach` of rows (`FileDiffScreen`'s `DiffRow`).
- The iOS 26 navigation bar holds its items to 36 pt high: a control that needs a 44 pt target (previous/next on the
  file screen) goes in a bottom pill (`safeAreaInset`), not the bar.
- The computer allows 20 `changes` reads a minute per phone: automatic re-reads are spaced (`ChangesModel.follow`,
  3 s) and always read the last change; never re-read on every count change.
- A new App Group needs an Apple Account in Xcode (Xcode › Settings › Accounts) or the developer portal: the App Store
  Connect API has no App Groups, and `xcodebuild` with the team API key stops with "Authentication failed" when
  automatic signing must make one (the Store build's `group.dev.useatelier.app`). App IDs, capabilities, profiles and
  uploads work with the key.
- A parent's `safeAreaInset(edge: .top)` doesn't move a `NavigationStack`'s bar down: the bar keeps to the window's
  safe area, under the inset. Stack the view above the app instead, as `DemoBar` sits in a `VStack` over `RootView`.
- Voice processing can give the microphone in several channels that don't say what they are, and an `AVAudioConverter`
  left to choose takes none of them: the recognizer hears silence, with no error, while the level (first channel) moves.
  `VoiceFeed` maps the first channel (`channelMap`). The engine logs the channels it gets (category `voice`).
- On an iPhone every start of an engine with voice processing stops it once more, 0.1 to 0.3 s later, with a
  configuration change (same formats, same route). Answering with a new engine brings the next change: rebuilt every 2 s,
  the microphone never heard a whole word while the voice screen said it was listening. The same engine starts again in
  place, voice processing still on (`RouteChanges`); only a change well after a start builds a new one. No test opens
  the microphone: a change there needs Settings › Voice check on an iPhone.
- `AtelierApp` builds `RootView` twice, for the real app and for the demo: an object `RootView` reads from the
  environment goes into both (the demo's from `DemoSession`), or the demo crashes on launch (`DemoUITests` catches
  it).
