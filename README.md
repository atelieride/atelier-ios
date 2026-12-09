# Atelier for iPhone

A SwiftUI app that pairs with Atelier on a Mac and shows its projects and sessions, opens their terminals and starts
new ones, end-to-end encrypted through a relay. How to work on it: [CLAUDE.md](CLAUDE.md); why it is built this way:
[docs/design.md](docs/design.md); the wire contract: [docs/protocol.md](docs/protocol.md).

## Builds and their names

| Build | Home Screen | Icon | Where it comes from |
|---|---|---|---|
| Debug | Atelier Local | amber frame, LOCAL (`AppIconLocal`) | Xcode, `scripts/try-local.sh` (`--device` for an iPhone on the cable or the Wi-Fi), the tests |
| Release | Atelier Dev | night frame, DEV (`AppIconDev`) | `scripts/testflight.sh`, for TestFlight |
| Store | Atelier | the plain icon (`AppIcon`) | `scripts/testflight.sh --store`, the App Store app (bundle id `dev.useatelier.app`, its own App Store Connect record) |

`project.yml` picks the name (`INFOPLIST_KEY_CFBundleDisplayName`) and the icon set
(`ASSETCATALOG_COMPILER_APPICON_NAME`) per configuration. `scripts/icon-badge.py` draws the two variants from
`AppIcon` (its header has the commands). Debug and Release share the bundle id `dev.useatelier.ios`: on one iPhone,
installing either replaces the other. Store is Release's code under its own App IDs and App Group
(`Config/Store.xcconfig`: `dev.useatelier.app`, `group.dev.useatelier.app`), so "Atelier" sits beside "Atelier Dev"
on the same phone, each paired on its own.

**A device build on another Apple Developer team** (`try-local.sh --device` signed by your own team): an App ID and
an App Group belong to the team that registered them, so set your own in `Config/Local.xcconfig`, for device builds
only (`ATELIER_BUNDLE_ID[sdk=iphoneos*]`, `ATELIER_APP_GROUP[sdk=iphoneos*]`, see the example); the simulators and
the tests keep the defaults. Every target's bundle id starts with `ATELIER_BUNDLE_ID`, and the entitlements and each
bundle's Info.plist (`AtelierAppGroup`, read by `SharedGroup`) name `ATELIER_APP_GROUP`. Pushes don't reach such a
build: the relay's APNs key sends for `dev.useatelier.ios`.

## Branches

- `main`: where work lands. Feature branches and worktrees merge into it.
- `dev` (on origin): what Atelier Dev, the TestFlight app, has. `scripts/testflight.sh` moves it to the commit it
  uploaded, fast-forward only; nobody commits on it.
- `prod` (on origin): what the App Store app has. `scripts/testflight.sh --store` uploads only a commit `dev` already
  has (the testers had it first) and moves `prod` to it. `ATELIER_STORE_FROM_ANY_COMMIT=1` lifts the rule, for a fix
  the owner sends to the App Store without the rest of `main`.

A release goes main → Atelier Dev (`scripts/testflight.sh` on main: `dev` follows) → App Store (`scripts/testflight.sh
--store` on that commit: `prod` follows, then App Store Connect's review).

**A device build on another Apple Developer team** (`try-local.sh --device` signed by your own team): an App ID and
an App Group belong to the team that registered them, so set your own in `Config/Local.xcconfig`, for device builds
only (`ATELIER_BUNDLE_ID[sdk=iphoneos*]`, `ATELIER_APP_GROUP[sdk=iphoneos*]`, see the example); the simulators and
the tests keep the defaults. Every target's bundle id starts with `ATELIER_BUNDLE_ID`, and the entitlements and each
bundle's Info.plist (`AtelierAppGroup`, read by `SharedGroup`) name `ATELIER_APP_GROUP`. Pushes don't reach such a
build: the relay's APNs key sends for `dev.useatelier.ios`.

## TestFlight

```sh
scripts/testflight.sh                 # archive, check, upload
scripts/testflight.sh --archive-only  # archive and check, nothing sent anywhere
scripts/testflight.sh --store         # the same for the App Store app "Atelier" (with any option above)
```

It archives a Release build ("Atelier Dev") for `generic/platform=iOS`, signed automatically for the team in
`Config/Local.xcconfig` (git-ignored: a new worktree needs its own copy), checks the archive, then exports it with
`method app-store-connect` and `destination upload`; it appears in TestFlight once Apple has processed it. The build number is the commit count of HEAD
(`ATELIER_BUILD_NUMBER` overrides it), so build from a commit: uncommitted changes are refused (`ATELIER_ALLOW_DIRTY=1`
overrides). The archive and its logs stay in `build/TestFlight/<build>-<commit>/` (`…-store/` for `--store`).

- **Release notes first**: the app shows [CHANGELOG.md](CHANGELOG.md) as "What's new" after an update, so each upload
  carries its own `## <build>` section, written as the last commit (it is the one that brings the count to that
  number). The check refuses an archive whose newest section isn't its build. These notes live only in the app:
  TestFlight's own "What to Test" stays empty.

- **The check before the upload** reads the archive itself: bundle ids (the app's, the notification extension's and the
  widget extension's, each embedded once), the name "Atelier Dev" (`--store`: "Atelier"), the build number (the
  extension's too), the `AppIconDev` set (`--store`: `AppIcon`) alone in the asset catalog, the two privacy manifests, the signature and the App Group, App Intent
  texts (titles, descriptions, phrases) that name no Apple product, "Mac" included, and none of the Debug build's
  extras (the ATS exception for local networking, the local network prompt, the fake host's launch arguments; the
  fake host itself ships, as the demo).
  `scripts/testflight.sh --check <archive>` runs it alone.
- **`--archive-only` asks the Apple account for nothing**: without `-allowProvisioningUpdates` it signs with the
  development certificate and profiles already on this Mac (those `try-local.sh --device` made), and stops if one is
  missing. The full run passes `-allowProvisioningUpdates`, so Xcode can make what distribution needs on the account:
  the App Store profiles of the app and its two extensions, and a cloud-managed distribution certificate.
- **Signing in** (2026-11-24): the full run signs in with the team's App Store Connect API key, which never expires
  until revoked, rather than Xcode's Apple Account session, which does (the upload then stops with "Failed to Use
  Accounts"). The key is shared by every app of the team in `Config/Local.xcconfig`: an Admin team key (App Manager
  uploads but can't renew certificates and profiles) whose `.p8` lives in
  `~/.appstoreconnect/private_keys/AuthKey_<key id>.p8` (mode 600, never in a repository), with
  `~/.appstoreconnect/api-key.env` holding `ASC_KEY_ID` and `ASC_ISSUER_ID` (the environment wins over the file).
  Without them the script falls back to Xcode's session; it says which one it uses.
- **Set up once** (done 2026-11-23): the App Store Connect app "Atelier Dev" with the bundle id `dev.useatelier.ios`,
  and its internal testing group "Atelier Dev Team". The App IDs (`dev.useatelier.ios`,
  `dev.useatelier.ios.notifications`) with push, and the App Group `group.dev.useatelier.ios`, were registered by the
  first `try-local.sh --device` build. The widget extension's App ID `dev.useatelier.ios.widgets`, in the same App
  Group, is registered by the first `try-local.sh --device` (or full `testflight.sh`) run after the widgets landed.
- **The App Store app** (2026-12-09): the App ID `dev.useatelier.app` was registered through the API for its App
  Store Connect record "Atelier"; its extensions' App IDs and the App Group `group.dev.useatelier.app` come from the
  first Store archive with `-allowProvisioningUpdates`. Pushes reach it once the relay sends for its topic too.
- **Export compliance**: the app encrypts its own traffic end to end (Noise on CryptoKit, PBKDF2 from CommonCrypto),
  with standard algorithms only. The owner's answer, given for builds 33, 79 and 124, is that it uses no non-exempt
  encryption: the Release Info.plist (`App/Support/Info.plist`) carries `ITSAppUsesNonExemptEncryption` false, so App
  Store Connect no longer asks for each build ("Missing Compliance"). Change that answer only with the owner.
- **Privacy manifests**: `App/Resources/PrivacyInfo.xcprivacy` (the app, SwiftTerm included: user defaults, and `fstat`
  in SwiftTerm's Kitty graphics) and `Sources/AtelierCore/PrivacyInfo.xcprivacy` (user defaults). App Store Connect
  refuses an upload whose binaries call a required-reason API without a declared reason, and each bundle declares what
  its own executable calls: the widget extension calls none itself (the snapshot file goes through AtelierCore, which
  has its manifest), so it has no manifest; a new call in its own code gets one.
- **Pushes**: the upload is signed for distribution, so the app gets production APNs tokens, and a Release build
  registers them as `production` with the computer. The relay then sends them through `api.push.apple.com` with the
  topic `dev.useatelier.ios`: its APNs key must be enabled for production, not only the sandbox.
- **After an upload**: the build shows under TestFlight › Builds › iOS within 5–30 minutes, first as processing. Once the
  encryption questions are answered, internal testers can install it (it reaches "Atelier Dev Team" by itself if the
  group distributes new builds automatically; otherwise add the build to the group). Apple writes to the account's
  email when processing finds a problem (a missing privacy reason, an invalid binary).
- **Adding a tester** (internal, up to 100, members of the team):
  1. App Store Connect › Users and Access › +: their name and the email of their Apple ID, a role (Customer Support is
     enough for TestFlight), access to Atelier Dev; they accept the emailed invitation.
  2. TestFlight › Internal Testing › Atelier Dev Team › Testers › +: pick them.
  3. They install TestFlight on the iPhone and accept TestFlight's emailed invitation ("View in TestFlight", or its
     redeem code); then Install. Later builds arrive in TestFlight by themselves.
