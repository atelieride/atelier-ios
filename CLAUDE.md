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
- **Only the "Atelier Test" simulator.** The scripts create it on first use. Never boot, erase or install on any other
  simulator or on a connected device: they belong to other work.
- **Secrets stay on the device:** keys in the Keychain (`WhenUnlockedThisDeviceOnly`, never synced), no terminal
  content or keys in logs, the fake host and the ATS exception for local networking only in Debug builds.
- **The Mac side is never yours to touch:** the live scripts start their own Atelier from source with a temporary
  home, a fresh project and the e2e stand-in for Claude Code.

## Layout

| Part | Where | Notes |
|---|---|---|
| Core | `Sources/AtelierCore/` | No UI: pairing codes and PBKDF2 (`Pairing/`), Noise XX / XXpsk3 on CryptoKit (`Noise/`), framing and fragments (`Channel/`), the app messages (`Protocol/`), the relay socket (`Relay/`), one computer's link (`Link/`), Keychain stores (`Store/`), the in-app fake host for Debug and tests (`Fake/`). |
| App | `App/Sources/` | SwiftUI screens: Welcome and pairing, sessions, terminal (SwiftTerm), settings; Aurora theme. |
| Tests | `Tests/` | `AtelierCoreTests` (Swift Testing), `AtelierUITests` (XCTest against the fake host; `AtelierLiveTests` only through `scripts/live-e2e.sh`), `Fixtures/` (test vectors). |
| Project | `project.yml` | XcodeGen. `Atelier.xcodeproj` and the Debug Info.plist are generated and committed (`scripts/generate.sh`); edit `project.yml`, never the project. |

## Commands

```sh
scripts/bootstrap.sh          # pinned XcodeGen into .tools/ (checksum-verified), then the project
scripts/generate.sh           # the project again after a project.yml change
scripts/test.sh               # unit + UI tests on "Atelier Test" (unit | ui, extra args go to xcodebuild)
scripts/screenshots.sh        # the UI tests' screenshots into .scratch/screens/
scripts/live-e2e.sh           # real relay + real hidden Atelier + this app, end to end (--link, --no-build)
scripts/try-local.sh          # the same pieces to try by hand, Atelier visible (--lan for a real iPhone)
```

The live scripts find `../atelier-relay` and Atelier's iPhone worktree by themselves (`RELAY_DIR`, `ATELIER_DIR`
override them), stop everything they started on exit or Ctrl+C, and leave screenshots in `.scratch/live/`. A device
build needs `Config/Local.xcconfig` (copy the example, set `DEVELOPMENT_TEAM`).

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
- `Tests/Fixtures/` holds vectors from elsewhere: the Noise test vectors (cacophony, AESGCM) and Atelier's interop
  vectors (`remote-interop-vectors.json`, from Atelier's `src/main/remote/interop-vectors.test.ts`). Never edit them
  by hand: a mismatch means one side is wrong. A file added there is bundled without regenerating the project.
