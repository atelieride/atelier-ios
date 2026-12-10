<div align="center">

<img src="docs/images/app-icon.svg" width="96" height="96" alt="Atelier">

# Atelier for iPhone

**Every session, in your pocket.**

The iPhone and iPad companion of [Atelier](https://github.com/atelieride/atelier): your Claude Code sessions keep
running on your computer, and your phone shows what each one is doing and lets you step in the moment one needs you.

[App Store](https://apps.apple.com/app/atelier-ide/id6845129532) · [Website](https://useatelier.dev) ·
[Atelier for Mac & Windows](https://useatelier.dev/download) · [Help](https://useatelier.dev/help#iphone) ·
[Privacy](https://useatelier.dev/privacy#iphone) · [What's new](CHANGELOG.md)

<a href="https://apps.apple.com/app/atelier-ide/id6845129532"><img src="docs/images/app-store-badge.svg" height="48" alt="Download on the App Store"></a>

[![App Store](https://img.shields.io/itunes/v/6845129532?label=App%20Store&color=8B5CF6)](https://apps.apple.com/app/atelier-ide/id6845129532)
![iOS 18+](https://img.shields.io/badge/iOS-18%2B-1B1B2E)
![iPhone & iPad](https://img.shields.io/badge/iPhone%20%26%20iPad-1B1B2E)
![Swift 6](https://img.shields.io/badge/Swift-6-EC4899)
![End-to-end encrypted](https://img.shields.io/badge/end--to--end-encrypted-34D399)
[![MIT license](https://img.shields.io/badge/license-MIT-8B5CF6)](LICENSE)

</div>

<img src="docs/images/hero.webp" width="100%" alt="Atelier for iPhone: every session at a glance, approving a command, answering Claude's question, the list and a session side by side on iPhone Duo, and the pairing screen">

## Features

- **Every session at a glance.** Which sessions need you, which are working and which are done, across your projects,
  workspaces and activities, in the colors your computer gives them.
- **Say yes from anywhere.** Approve or deny Claude's commands and answer its questions with a tap. A permission
  can be answered from its notification too, through Face ID.
- **Follow the conversation.** Read a session's conversation as it happens, and send Claude a message or a picture.
- **See what changed.** The files a session touched, with their added and removed lines, filtered as on your
  computer.
- **The real terminal, when you need it.** Open the session's own terminal and type into it, at the computer's size
  or fitted to the phone.
- **Start and tidy sessions.** Start a session in any project with the Claude account you pick; rename, resume or
  close sessions, and keep your workspaces in order.
- **Limits in view.** Each Claude account's 5-hour and weekly use, and a warning when you start a session on an
  account near its limit.
- **Widgets and controls.** Home Screen and Lock Screen widgets, Control Center controls and App Shortcuts.
- **It looks like your Atelier.** The app wears your computer's theme, or one of eight you pick, app icon included.
- **Room to spread out.** On iPad and on an open iPhone Duo, the list and a session sit side by side.

## Get started

You need [Atelier](https://useatelier.dev/download) on your Mac or Windows PC: it is free, and your sessions run your
own Claude Code, on your own Claude plan.

1. Install **Atelier IDE** from the [App Store](https://apps.apple.com/app/atelier-ide/id6845129532).
2. On your computer, open Atelier › **Settings › iPhone**, turn on **Allow access from iPhone** and choose
   **Pair iPhone…**
3. In the app, scan the QR code (or type its 12-character code), then choose **Allow** on the computer.

Atelier has to keep running on the computer; its windows may be closed. No computer at hand? Tap **Try without a
computer** on the first screen: the whole app on a made-up computer, nothing in it real, nothing leaving the phone.

<p align="center">
  <img src="docs/images/ipad.webp" width="480" alt="Atelier on iPad: the sessions list beside a session's conversation">
</p>

## Private by design

- **End-to-end encrypted.** The phone and the computer pair with a one-time code and talk over Noise (XXpsk3, then
  XX, on CryptoKit). Sessions, terminals, conversations, pictures and notifications are encrypted on one side and
  decrypted on the other.
- **A relay that can't read.** Both sides dial out to [Atelier Relay](https://github.com/atelieride/atelier-relay),
  which forwards bytes it cannot read and logs none of them. Settings › iPhone › Advanced on the computer takes a
  relay of your own instead.
- **Sealed notifications.** Your computer seals each notice for your iPhone alone: Apple's push service carries "A
  session needs you" until the phone opens it.
- **Nothing to sign up for.** No account, no analytics, no tracking. The pairing keys stay in the iPhone's Keychain,
  never synced.

The details are on [useatelier.dev/privacy](https://useatelier.dev/privacy#iphone); the wire contract is
[docs/protocol.md](docs/protocol.md).

## Build from source

You need Xcode (the app is built and tested with Xcode 27); `scripts/bootstrap.sh` fetches the rest.

```sh
scripts/bootstrap.sh    # a pinned, checksum-verified XcodeGen, then the Xcode project
open Atelier.xcodeproj  # the Debug build installs as "Atelier Local"
scripts/test.sh unit    # the unit tests (no argument: unit and UI tests)
scripts/try-local.sh    # the app with a local relay and Atelier from source
```

`scripts/try-local.sh` and `scripts/live-e2e.sh` also need Node.js 22, and
[atelier-relay](https://github.com/atelieride/atelier-relay) and [atelier](https://github.com/atelieride/atelier)
checked out next to this repository (run `npm install` in atelier-relay once). They start Atelier from source with a
temporary home of its own; its Claude sessions run your Claude Code on your default account, or a stand-in with
`--fake-claude`. To run the app on your own iPhone, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`
and set your team; for a team other than Atelier's, the example also names the bundle id and App Group to set.

| Folder | What it holds |
|---|---|
| `Sources/AtelierCore` | No UI: pairing, Noise on CryptoKit, framing, the protocol's messages, the relay socket, Keychain stores, the fake host the demo and the tests use |
| `App/Sources` | The SwiftUI app: pairing, sessions, conversations, the terminal (SwiftTerm), changes, settings, the Aurora theme and its motion |
| `Extensions/Notifications` | The notification service extension that opens what a computer sealed for this phone |
| `Extensions/Widgets` | Widgets, Lock Screen widgets, controls, intents and App Shortcuts |
| `Tests` | Unit tests (Swift Testing) and UI tests (XCTest, against the fake host) |
| `scripts` | Bootstrap, tests, screenshots, the live end-to-end check, releases |

[CLAUDE.md](CLAUDE.md) has the conventions and the pitfalls (for you and for your agent),
[docs/design.md](docs/design.md) why it is built this way, and [docs/releasing.md](docs/releasing.md) how a build
reaches TestFlight and the App Store.

## Contributing

Issues are welcome: bugs, ideas and questions alike. For a pull request, please open an issue first so we can agree
on the change. A change to the protocol starts in [atelier-relay](https://github.com/atelieride/atelier-relay), whose
`docs/protocol.md` this repository copies.

To report a security problem, write privately to [hello@useatelier.dev](mailto:hello@useatelier.dev) with "Security"
in the subject, never in a public issue ([Atelier's security policy](https://github.com/atelieride/atelier/blob/main/SECURITY.md)).

## License

[MIT](LICENSE) © Francesco Musso. The bundled fonts, Instrument Sans and JetBrains Mono, keep their own license, the
SIL Open Font License ([App/Resources/Fonts](App/Resources/Fonts)).

Atelier is an independent project, not affiliated with Anthropic. Claude and Claude Code are trademarks of Anthropic.
iPhone, iPad and App Store are trademarks of Apple Inc.
