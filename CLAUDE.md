# CLAUDE.md

Atelier for iPhone: a SwiftUI app (iOS 18+, Swift 6) that pairs with Atelier on a Mac and shows its projects and
sessions, opens their terminals and starts new ones. Both sides dial out to a relay (the `atelier-relay` repository)
that forwards end-to-end encrypted bytes it cannot read. The wire contract is [docs/protocol.md](docs/protocol.md), a
copy of the relay's: change it there first, then here and in Atelier. Why things are built this way:
[docs/design.md](docs/design.md).

## Working rules

- **English everywhere:** code, identifiers, comments, test names, commit messages, UI strings.
- **A failing test first**, for every change. Screens are proven with a UI test against the fake host and a screenshot
  you actually look at (`scripts/screenshots.sh`).
- **Two simulators only:** "Atelier Test" (an iPhone 17 Pro; the scripts create it on first use) and "Atelier Test
  Duo" (a folded iPhone Duo, `--duo`, e.g. `scripts/test.sh --duo`; the scripts never create it). Never boot, erase or
  install on any other simulator, nor on a connected device outside `try-local.sh --device`: they belong to other work.
- **Silent tests** (a simulator plays its sounds through the Mac's speakers): test pushes carry no `sound`, keyboard
  clicks go off before anything types, the live relay runs with blank APNs credentials (`wrangler dev --var` beats
  `.dev.vars`), and since the notification permission survives until the app is removed, `push-check.sh` removes it.
- **Secrets stay on the device:** keys in the Keychain (`WhenUnlockedThisDeviceOnly`, never synced; push keys
  `AfterFirstUnlockThisDeviceOnly` in the group `group.dev.useatelier.ios`, so the extension reads them while the phone is
  locked), no terminal content or keys in logs, the fake host and the ATS exception for local networking only in Debug
  builds.
- **The Mac side is never yours to touch:** the live scripts start their own Atelier from source with a temporary
  home and a fresh project; `live-e2e.sh` runs the e2e stand-in for Claude Code, `try-local.sh` the real one on the
  default account (`--fake-claude` for the stand-in).

## Layout

| Part | Where | Notes |
|---|---|---|
| Core | `Sources/AtelierCore/` | No UI: pairing codes and PBKDF2 (`Pairing/`), Noise XX / XXpsk3 on CryptoKit (`Noise/`), framing and fragments (`Channel/`), the app messages (`Protocol/`), the relay socket (`Relay/`), one computer's link (`Link/`), Keychain stores (`Store/`), the in-app fake host for Debug and tests (`Fake/`). |
| App | `App/Sources/` | SwiftUI screens: Welcome and pairing, sessions, terminal (SwiftTerm), settings; Aurora theme. |
| Notifications | `Extensions/Notifications/` | The notification service extension: opens what a computer sealed for this device (protocol §7). Links AtelierCore, embedded once in the app. |
| Config | `Config/` | `Base.xcconfig`, the git-ignored `Local.xcconfig` (the signing team), the app's and the extension's entitlements (push, App Group `group.dev.useatelier.ios`). |
| Tests | `Tests/` | `AtelierCoreTests` (Swift Testing), `AtelierUITests` (XCTest against the fake host; `AtelierLiveTests` only through `scripts/live-e2e.sh`, `PushCheckTests` only through `scripts/push-check.sh`), `Fixtures/` (test vectors). |
| Scripts | `scripts/` | The commands below, and `seal-push.swift`: seals a notice as a computer does and prints the APNs payload, without a sound, for `push-check.sh`'s `simctl push`. |
| Project | `project.yml` | XcodeGen. `Atelier.xcodeproj` and the Debug Info.plist are generated and committed (`scripts/generate.sh`); edit `project.yml`, never the project. |

## Commands

```sh
scripts/bootstrap.sh          # pinned XcodeGen into .tools/ (checksum-verified), then the project
scripts/generate.sh           # the project again after a project.yml change
scripts/test.sh               # unit + UI tests on "Atelier Test" (--duo; unit | ui, extra args go to xcodebuild)
scripts/screenshots.sh        # the UI tests' screenshots into .scratch/screens/
scripts/push-check.sh         # a sealed push on a simulator, then a tap opens its session (--duo)
scripts/live-e2e.sh           # real relay + real hidden Atelier + this app, end to end (--link, --duo, --no-build)
scripts/try-local.sh          # the same pieces to try by hand, Atelier visible, Claude sessions on your real
                              # Claude Code (--lan, --duo, --hidden, --fake-claude, --device <UDID or name>)
```

The live scripts find `../atelier-relay` and Atelier's iPhone worktree by themselves (`RELAY_DIR`, `ATELIER_DIR`
override them), stop everything they started on exit or Ctrl+C, and leave screenshots in `.scratch/live/`.
`try-local.sh --device` (implies `--lan`) builds for a real iPhone signed for the team in `Config/Local.xcconfig`
(copy the example, set `DEVELOPMENT_TEAM`), installs and opens it with `devicectl`, and leaves it there on Ctrl+C. It
is the only place that passes `-allowProvisioningUpdates`: the first build registers the App IDs, the App Group and
the iPhone on that team's account.

## Pitfalls we already hit

- Command-line builds need `-skipPackagePluginValidation -skipMacroValidation` (SwiftTerm), and tests run with
  `-parallel-testing-enabled NO`: parallel runs clone the simulator.
- Xcode 27 has no Simulator.app; Device Hub replaced it.
- `xcodebuild test-without-building` passes environment variables to UI tests only with the `TEST_RUNNER_` prefix.
- A skipped test still exits 0: a live run checks the result bundle that its test really ran and passed.
- CryptoKit traps on a `Data` slice whose `startIndex` isn't 0: hand it zero-based copies.
- Keep `AtelierTerminalView` non-opaque: SwiftTerm clears each frame to transparent, and an opaque view paints that
  black.
- The terminal caret is steady: with a blinking one the app never goes idle and XCTest waits 60 s per keystroke.
- Fake-host markers the UI tests type or search for contain no I, L or O: they normalise to 1 and 0.
- The core's `Layout` type clashes with SwiftUI's: write `AtelierCore.Layout` in the app.
- List rows are lazy: a UI test scrolls to a row (`scrollTo`) and waits for the list to stop before tapping it.
- Alert text fields drop accessibility identifiers (`app.alerts.textFields`), and an identifier on a container
  overrides its children's.
- Async notification-center delegate callbacks crash on a tap: use the completion-handler forms, answered on the main
  thread.
- `simctl push` skips the notification service extension: its banner keeps the relay's generic text.
- Xcode 27.2 can't fold or unfold the Duo.
- The simulators run in Italian, so system alerts are in Italian.
- A simulator gets a real APNs token, so the live check registers for pushes for real.
- `Tests/Fixtures/` holds vectors from elsewhere: the Noise test vectors (cacophony, AESGCM) and Atelier's interop
  vectors (`remote-interop-vectors.json`, from Atelier's `src/main/remote/interop-vectors.test.ts`). Never edit them
  by hand: a mismatch means one side is wrong. A file added there is bundled without regenerating the project.
