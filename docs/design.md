# Atelier Remote: design (v1)

The wire protocol is in [protocol.md](protocol.md); this document says what we build around it and why.

## Intent

Atelier users run many Claude Code sessions on their computer. When they step away, they want to keep an eye on those
sessions and act on them from their iPhone: see which session waits for them, open it, answer, type, start a new
one. This is meant for every Atelier user eventually (App Store), so it is built properly and securely from the start.

## Goals (v1)

- Pair an iPhone with an Atelier by **QR code** or by **typing a 12-symbol code**. No accounts.
- From the phone: projects, their sessions and each session's state, live; open a session's terminal full screen,
  read and type (with the keys an iPhone lacks); start a new Claude session or terminal in a project.
- Works at home and away: both sides dial out to a **relay**, which forwards end-to-end encrypted traffic it cannot
  read. During development the relay runs on the developer's Mac; later it is deployed to Cloudflare with the same
  code.
- Atelier shows that a phone is connected (footer pill) and which sessions are open on it (a phone badge on the tab
  and the sidebar row).
- Atelier lists paired devices and can remove any; removing closes its connection at once.

## Non-goals (v1)

- Push notifications while the app is closed (needs an APNs sender; the relay is where it will live).
- Using the phone while Atelier is quit (Atelier must run; its windows may be closed).
- Editor, files, git, diffs, Source Control, Settings from the phone. Closing or renaming sessions from the phone.
- Accounts, multi-user sharing, Android, a direct LAN connection.

## Anti-goals (failure even if it works)

- The relay, or anyone on the network, able to read or alter what flows between phone and computer.
- Atelier accepting inbound connections or listening on any port.
- A paired phone usable by whoever picks it up unlocked: the app locks behind Face ID / passcode.
- Any change to `atelierd` (a change there forces an `atelierd` restart that closes users' sessions).
- Tests touching the developer's own Atelier, Keychain, clipboard, or the user's simulators.

## Constraints from Atelier

- Network from the main process only, in modules allowed by `tests/integration/connectors-readonly.test.ts` (the
  relay client is added there with its reason; the token `WebSocket` must not appear elsewhere in `src/`).
- Secrets at rest through `safeStorage` via the existing secret store (`secretStoreFor`, faked in e2e with
  `ATELIER_TEST_FAKE_SAFE_STORAGE=1`). If encryption is unavailable, remote access stays unavailable (never plaintext
  keys).
- Files under `ATELIER_HOME` written atomically 0600 and listed in `tests/integration/write-apis.test.ts`.
- New source files and specs get their line in `tests/e2e/areas.ts`; new `window.atelier` methods get demo answers
  (inert, `notInDemo`); menu items get palette entries and keep `shortcuts-menu` green; comments stand on their own;
  `public-tree` stays green.
- Test-only switches go through `devEnv()` (e.g. `ATELIER_TEST_RELAY_URL`).

## Approaches considered

1. **Relay with end-to-end encryption (chosen).** Both sides dial out; works anywhere; the computer opens no port;
   one code path to build and test; same model as other remote-control products. Costs a small hosted service later
   (Cloudflare Workers + Durable Objects, free tier at first).
2. **Direct LAN connection first, relay later.** Faster on the same Wi-Fi, but Atelier would listen on the network
   (the riskiest part), needs Local Network permissions on both sides, and works only at home. Rejected.
3. **Tailscale-style bring-your-own network.** No service to run, but every user must install and configure a VPN.
   Rejected for an App Store product; a self-hosted relay covers the "no third party" case later.

Pairing by account was set aside for later; QR and typed code first (decided with the product owner).

## Decisions

### Relay (`atelier-relay`)

- Cloudflare Worker in TypeScript with Durable Objects using the WebSocket Hibernation API: one `Room` object per
  `roomId`, one small object per pairing `lookup` (or a room-side index) to resolve offers, auto-responded keep-alives
  so idle rooms cost nothing.
- `npm run dev` runs it locally with `wrangler dev` (workerd) on 127.0.0.1, reachable from the Simulator at
  `http://localhost:8787`; `npm run dev:lan` (`--ip 0.0.0.0`) adds a phone on the same Wi-Fi at
  `http://<Mac LAN IP>:8787`.
- Tests with Vitest in the Workers runtime (`@cloudflare/vitest-pool-workers`), covering every rule in protocol §4:
  auth, replacement, offers and expiry, routing, framing, limits, close codes.
- Deployment (`wrangler deploy`, domain `relay.useatelier.dev`) is a later step that needs the product owner's
  Cloudflare login.

### Atelier (Mac side)

- New main-process module `src/main/remote/` (the name `companion` is taken by Ask):
  - `noise.ts`: Noise XX / XXpsk3 over `node:crypto` (X25519, AES-256-GCM, SHA-256, HMAC), validated against
    the official cacophony vectors for both protocol names, plus interop vectors it generates for the iOS app.
  - `code.ts`: pairing code generation (CSPRNG), normalisation, formatting, PBKDF2 derivation (protocol §2).
  - `identity.ts`: `roomSecret` and `hostStatic`, created on first enable, stored encrypted via the secret store.
  - `devices.ts`: `ATELIER_HOME/remote/devices.json` (0600): `{ id, name, model, key, pairedAt, lastSeenAt }`.
  - `relay-link.ts`: the only file with a WebSocket (Node's global client); auth, reconnect with jittered backoff,
    channel multiplexing. Relay URLs: `https` anywhere, `http` only to loopback and private addresses.
  - `channel.ts`: one Noise session per device channel, fragmentation, strict zod schemas for every message, the
    limits of protocol §6.4.
  - `remote-hub.ts`: state publishing (from `TerminalHub.allTerminals()` / `onTerminals`, open windows, recent
    projects, project colors), attach/detach/input/resize as a non-window watcher of `TerminalHub`, session creation
    through a hub method modelled on `createAutomatedSession` (with `freshEnv`, the same `sessionCommand` /
    terminal profile the UI uses, cwd = project root), the size policy of protocol §6.3, pairing (code lifetime,
    attempts, the confirmation round-trip with the renderer), device removal.
- Settings: `remoteAccess` (boolean, default false) and `remoteRelay` (string URL, default
  `https://relay.useatelier.dev`); test override `ATELIER_TEST_RELAY_URL` through `devEnv()`. With `remoteAccess`
  off, no relay connection exists.
- UI (Aurora, existing patterns):
  - Settings › **iPhone**: "Allow access from iPhone" toggle; "Pair iPhone…"; paired devices (model, connected now
    or last seen, Remove); Relay server field with a hint.
  - **Pairing sheet** (modal): QR code (inline SVG), the code in JetBrains Mono (`7K4Q-9MXD-2HTR`), a countdown that
    renews the code by itself, two short steps. When a phone presents the code, the sheet turns into the question
    "Allow iPhone 16 Pro to use Atelier?" with Allow / Deny; success closes it with a toast "iPhone paired".
  - **Footer pill** while a device is connected (phone icon, soft glow); tooltip names the devices; click opens
    Settings › iPhone.
  - **Phone badge** on tabs and sidebar rows of terminals a device is attached to (like the popped-out marker).
  - Menu item and palette command "Pair iPhone…".
- Tests: unit tests per module (vectors, schemas, stores, relay link against an in-process test relay built on the
  `ws` dev dependency); a Playwright e2e with a fake phone (Node, using `noise.ts`) through the test relay: pair by
  code, Allow, receive state, attach, type `echo`, see the output, pill and badge visible (screenshots through
  `look()`), remove the device and see the phone dropped.

### iOS app (`atelier-ios`)

- SwiftUI, iOS 18+, iPhone first (iPad works). Project generated by XcodeGen from `project.yml` (binary fetched by a
  script into the repo, git-ignored, checksum-verified; the generated project is committed so Xcode opens it as is).
- Dependencies: **SwiftTerm** (MIT) for the terminal. Crypto with CryptoKit (X25519, AES.GCM, SHA-256, HMAC) and
  CommonCrypto (PBKDF2). No other third-party code.
- Keys in the Keychain (`WhenUnlockedThisDeviceOnly`, never synced). App lock with Face ID / passcode at launch and
  after a minute in the background; a privacy cover hides content in the app switcher. No terminal content in logs.
- Screens: Welcome (Scan QR / Enter code) → Pairing (waiting for "Allow" on the computer) → Sessions (projects with
  their color, sessions with state dot and label, waiting ones stand out; computer name and connection state on
  top; the bar's "+" opens the New session sheet already filled, a window's, workspace's or activity's own "+" starts
  a Claude session there at once) → Terminal (SwiftTerm full screen, Aurora colors, JetBrains Mono, accessory bar
  Esc · Tab · Ctrl · arrows · ⇧⏎ · paste; "Fit to iPhone" when another view owns the size) → Settings (paired
  computers and Unpair, app lock, about; Debug builds: relay override).
- Default relay: Release `https://relay.useatelier.dev`; Debug `http://localhost:8787`. ATS exceptions for local
  networking only in Debug.
- Tests: unit tests for Noise (cacophony + interop vectors), code derivation, framing and message coding; UI tests
  against an in-app fake host.

## Local end-to-end check (the milestone)

1. `atelier-relay`: `npm run dev` (relay on port 8787).
2. A dev Atelier from Atelier's current `origin/main` (the live scripts' own clone in `.scratch/live-atelier`, or
   `ATELIER_DIR`) with its own temporary `ATELIER_HOME`, relay set to `http://localhost:8787`, remote access on.
3. The app in a dedicated Simulator (never the existing ones): Enter code → Allow on the computer → sessions appear →
   open one → type → it shows in Atelier; Atelier shows the pill and the badge. Screenshots of both sides.
4. Then on the real iPhone (installed by cable): relay set to the Mac's LAN address on both sides, scan the QR.

## Left to the builders

Exact component structure, file names inside each module, styling details within Aurora, reconnect timings, how the
fake host and the fake phone are organised, and anything protocol.md and this document leave open, as long as it
keeps their rules.

## v1.1: the phone shows what the sidebar shows

Decided with the product owner after trying v1 on the Simulator: the phone should carry everything Atelier knows
about sessions, arranged as the desktop arranges it, plus push notifications, before anything goes online. Protocol
§6.1, §6.2, §6.5 and §7 hold the contract.

### Goals

- **The same arrangement as the sidebar**: workspaces, their activities (in their colors), and the sections Needs you
  / Ready for review / Working / Idle when grouping by state, Resume, Terminals; pins and manual order as on the Mac.
- **Everything a row shows on the Mac**: the session's color, what it is doing or waiting for, the context ring, model,
  account, Plan/Bypass, subagents, ports, the pull request and its checks, cost, "28m ago"; and on top the 5-hour and
  7-day limits of each Claude account with the time to reset.
- **Actions**: Allow / Deny a permission straight from the row (acted on only while that same request is still
  pending), Resume and Dismiss, Rename, Close (confirmed on the phone), New session inside a workspace or activity:
  its "+" starts one at once on the account its sessions share (else the default), held it offers another account, a
  terminal or the sheet.
- **Push notifications** with the app closed: a session waiting, finished, stopped with an error. The phone rings
  **only while the user is away from the Mac** (the Mac idle for 2 minutes or its screen locked); Settings › iPhone in
  Atelier chooses the events (all three on by default; "finished" honours Atelier's "only after working for") and can
  turn the "only when away" rule off. The text is sealed for the phone: neither the relay nor Apple reads it. A tap
  opens the session.
- **iPhone Duo from the start**: folded, the content fills the left and the actions sit in a vertical rail on the
  right, under the clock, where the system puts its own status column and Dock; unfolded, the list and the terminal
  side by side. Touch ID unlocks it. The tests run on two iPhone 17 Pro simulators; the Duo layout is checked by hand.

### Non-goals (still)

Editor, files, diffs, git, Settings from the phone; Ask; answering a question (AskUserQuestion) or a plan from the row
(they open the terminal); actions inside a notification; Android; accounts.

### Decisions

**Atelier.**
- Workspaces, activities, pins, manual order and group-by-state live in each project window's renderer
  (localStorage). The project's main window sends a snapshot of them to main whenever they change (one new IPC,
  strict schema, app pages only); main keeps the last one per project, persists it in `ATELIER_HOME/remote/layouts.json`
  (0600, atomic) so the phone has it while the window is closed, and sends `layout`. Nothing in the desktop's own
  behaviour changes.
- `section` and `detail` are computed in main with the same rules as the sidebar's grouping and row subtitle; a test
  holds main's results equal to the renderer's for every state.
- `wait` is a digest of the terminal id and the session's current wait (its state, wait kind, activity and last
  update), so an `answer` meant for an earlier request is refused.
- New sessions from the phone join their `place` through the project's window when it is open; otherwise they land
  where Atelier puts new rows (the place in front).
- Push decisions reuse Atelier's own notification trackers (waiting, finished after the minimum working time,
  error), grouped the same way, at most one notice per session every 30 s. "Away" comes from the system's idle time
  and lock state.
- The account list and usage come from Atelier's accounts and the status-line usage it already collects: names and
  colors only.

**iOS app.**
- The grouping of §6.5 as a pure, unit-tested model in AtelierCore; the views only draw it.
- A notification service extension target and an app group shared with the app, for the push keys. The app asks for
  notification permission after the first pairing, with a short explanation, and registers with the host on every
  connection (tokens change).
- Adaptive layout by size class and by the window's safe area: the Duo's folded screen has its status column on the
  right, which becomes the action rail.

**Relay.**
- `push` on the host connection; APNs over HTTPS with an ES256 provider token signed by WebCrypto from secrets
  (`APNS_KEY_P8`, `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_TOPIC`), never logged; per-room counters as the only new
  state. The first step is a spike proving APNs is reachable from `wrangler dev` and from a deployed Worker (APNs
  speaks HTTP/2 only).

### What the product owner provides, when the code is ready

On developer.apple.com: the App ID `dev.useatelier.ios` with Push Notifications and an App Group, the extension's App ID,
and an APNs authentication key (`.p8`, its key id, the team id). Until then pushes are tested with `simctl push`
(the extension and the tap) and the relay against a mocked APNs.

## v1.2: widgets

Decided with the product owner on a canvas of proposals (every one approved): what waits for you, the sessions to
open, and starting a session, at a glance, outside the app.

### Goals (stage 1: the iPhone alone)

- **Home Screen widgets**, in Aurora, drawn like the app's rows (session color, state ring, sections):
  - *Needs you*: small (how many sessions wait, the first in line; "All clear" when none), medium (the first request
    with **Allow / Deny**, or a question with **Answer**, and an arrow to the next one).
  - *Overview*: small (Needs you / Working / Ready for review counts and a bar).
  - *Sessions*: large (every section with its rows and a "+" for a new session), medium (the four most recent).
  - *Session*: small, one session the person picks (by default the most recent working one): what it is doing now,
    model and context, or how it ended.
  - *New session*: small (four shortcuts, or one big button), medium (up to six shortcuts). A shortcut is a project,
    Claude or Terminal, and an account; by default the first listed projects, Claude, the default account.
  - *Claude usage*: small (one account's 5-hour and 7-day rings), medium (every account's bars, amber near the limit
    and rose at it, as the app's usage); a tap opens the app's usage.
- **Lock Screen widgets** (monochrome there): inline ("2 waiting · 3 working"), circular (the count; New session),
  rectangular (the first waiting session; the overview; usage). Session titles are privacy-sensitive: hidden while
  the phone is locked, counts stay.
- **Controls** (Control Center, the Lock Screen's two buttons, the Action button): New session, New terminal, Needs
  you. **App Shortcuts** start a session from Siri and Shortcuts.
- **Every Allow or Deny made outside the app passes through Face ID** (the product owner's rule). A widget can't ask
  for Face ID itself, so the tap opens Atelier on a confirmation of that very request, Face ID runs, and the answer
  is sent; a request that changed meanwhile is refused as in the rows. The Face ID that unlocked the app for that tap
  (the app was locked when the link arrived) counts; an earlier unlock doesn't.
- Widgets show where their data stands: the computer's name and whether it was online, "Updated 12m ago" once the
  data is more than ten minutes old, and a "Pair your Mac" state before any pairing.

### Non-goals (stage 1)

Live Activities and the Dynamic Island; widgets fresh while the app is closed and no notification arrives (both need
the computer to push updates: stage 2, with Atelier and the relay, still sealed end to end); choosing among several
paired computers (widgets follow the computer the app shows); answering a question or a plan from a widget.

### Decisions

- **One snapshot, shared.** The app writes what widgets need (computer name and status, projects, sessions with
  their section and when they entered it, accounts and their limits) as one JSON file in the App Group container,
  file protection *complete until first user authentication* (Lock Screen widgets render while locked). It writes it
  at most once a second, only when what widgets show changed, then asks WidgetKit to reload. The notification service
  extension patches it from each notice it opens (a session now waiting, finished or stopped) and reloads too.
- **Taps are links into the app**: `atelier://open` (a session), `atelier://needs` (the list), `atelier://new` (start
  a session, then open it), `atelier://answer` (the Face ID confirmation), `atelier://usage` (every account's limits).
  Each names the computer; the app waits for the app lock (also while it comes back from the background, before the
  relock is decided), then for the computer's connection (up to 15 s) before acting, and says so when it can't. A
  new session opens only if nothing new has come over the screen the link took over by the time the computer answers
  (as from the New session sheet): once the person has opened another session, a sheet or anything else meanwhile,
  the waits included, it only joins the list; an alert already up as the link came doesn't count. The same link
  again while its session is being started starts no second one: it takes the screen over again. The only intents
  that run without opening the app change nothing on the computer (the arrow to the next request). The snapshot also
  notes which computer it shows: a notice from another paired computer leaves it alone.
- **A widget extension target** (`AtelierWidgets`) links AtelierCore like the notification extension and bundles the
  Aurora fonts. The widget views are compiled into the app too, for a Debug-only gallery the UI tests screenshot.

### Checked on a device

Only a real iPhone can confirm these (the simulator can't add widgets from the gallery, run the notification
extension, or show Control Center and the Action button for an app). Unchecked until the product owner ticks them.

- [ ] Each widget can be added from the Home Screen gallery, in every size listed above, and shows the computer's data.
- [ ] A widget tap with the app closed opens the right place (a session, the list, a new session).
- [ ] Allow from a widget asks Face ID once, then answers; the Face ID that unlocked the app for that tap is not asked again, but an unlock from before the tap doesn't count.
- [ ] Lock Screen widgets hide session titles while the phone is locked and keep the counts.
- [ ] The controls in Control Center, the Lock Screen's two buttons and the Action button start a session through the
      app.
- [ ] A notice updates a widget while the app is closed (the notification extension patches the snapshot).
- [ ] Shortcuts lists "Start a session" once, and Siri runs it.

## v1.3: the windows the Mac has open

Asked by the product owner after using the TestFlight build: the phone listed every recent project, even one never
open on the Mac, and nothing could be folded, closed or opened.

### Goals

- **The list shows the windows open on the Mac**, as the Mac does. A window whose sessions were kept running when it
  closed isn't listed either (the product owner's choice); its notifications still come and open their session.
- **Each window folds** on the phone (its own fold, like a workspace's), its head keeping the dot of what is most
  pressing in it.
- **A window's head is a band of its color**, as the window's header on the Mac: the project's color at 11 % behind
  it (a little stronger than an activity's 8 %, and only behind the head), its name 35 % of the way to that color.
  It reads as a level above its workspaces, whose heads keep their place and glyph, and it wears no dot of its own:
  on the list, dots are states. A window with no color gets the band in `--text-4`.
- **Off the list, a project is its name in its color**, 60 % of the way to it (no band carries the color there), and
  nothing beside it: a session's header, the New session sheet's places (only a window glyph, in that tone), the
  answer and move sheets, a new or renamed workspace's or activity's sheet. Dots are for states only, everywhere. A
  project with no color (project colors off on the Mac) keeps the tone of the line it is on, never louder than it.
- **Swipe left to close** a window, a workspace or an activity, confirmed on the phone with the choices the Mac gives:
  a window with work going on keeps it running or stops it; a workspace's or an activity's rows move (to the workspace
  above, or the activity's workspace) or stop, Claude sessions under Resume. The last workspace stays.
- **+ held › Open Window** lists the windows the Mac knows but hasn't open (its recent projects, and closed ones still
  running something, with how many); choosing one opens it on the Mac. A session started on the phone in a closed
  project opens its window there too.

### Decisions

- Protocol §6.2 gets `openWindow`, `closeWindow` and `closePlace`. The phone decides when to ask about busy rows from
  what it sees (Claude working or waiting, a terminal running a command); without the phone's answer the Mac follows
  its own setting, keeping things running where it would have asked.
- An Atelier older than these messages answers `invalid` "This message is not one Atelier understands.": the phone
  says to update Atelier on the computer.

## v1.4: the phone dresses like the computer

Asked by the product owner: Atelier on the computer has eight themes and its terminal settings, and the phone always
wore Aurora and a terminal of its own.

### Goals

- **By default the phone wears the shown computer's look:** its theme (light ones too), terminal colors (follow the
  theme or always dark), terminal font, size, line height, cursor shape and blinking. Widgets wear it too.
- **Settings › Appearance › Customize on this iPhone** picks the same things on the phone, for the phone only; turned
  off, it follows the computer again, and turned on again it finds its choices where they were.

### Decisions

- Protocol §6.1 gets `look`: the theme in use, the terminal settings and every theme with its colors resolved by
  Atelier from its own CSS tokens. The phone never drifts from the computer, and a theme added to Atelier reaches the
  phone without an update. Each computer's last look is kept (`LookCache`), so the phone dresses like it offline.
  Aurora stays built in (`ThemePalette.aurora`, checked equal to Atelier's by the vector tests) for pairing and for
  computers that send no look.
- Aurora's tokens read the look worn (`LiveLook`), an observable the views track: a change re-renders what reads it,
  with no theme passed around, crossfading quietly (instant under Reduce Motion).
- A light theme picked on the phone while the computer's terminals are dark keeps the phone's terminals dark by itself
  (Claude Code paints its own colors, chosen there), saying why; picking Terminal colors by hand ends that.
- Light terminals hold programs' colors to a 4.5 contrast, as Atelier's do. A computer's font the phone hasn't got is
  JetBrains Mono; the phone offers JetBrains Mono, SF Mono, Menlo and Courier New.
- Not inherited: the interface size and Reduce Motion (iOS's own settings), project colors (already the computer's).
- The fake host sends Atelier's real look (`FakeLook`, from the vector file) wearing `-FakeHostTheme` (Aurora by
  default) with the phone's own terminal, so the screens the other tests know stay as they were.

## v1.5: Claude sessions as a conversation

Asked by the product owner: a Claude Code session on the phone was only a mirror of the computer's terminal, hard to
read and to answer on a small screen.

### Goals

- **A Claude session opens as a conversation**: a native list of what was said (prompts, replies, tool calls, todos,
  interruptions), live, with Markdown drawn as text, and a composer to write to Claude and a Stop button while it works.
- **Claude Code's own dialogs become cards**: a permission, a plan, one or several questions, a menu, the folder trust.
  Each is answered from the phone, or left for the terminal when it can't be read.
- **The computer's terminal never moves or resizes** because the phone looks at a conversation. ··· › Open Terminal
  keeps today's mirror, opened at the computer's size and scaled to fit the iPhone.
- **Conversation or Terminal style**, a Settings choice ("Claude sessions", Conversation by default): the same list
  and stream, drawn either as cards and bubbles or as Claude Code's own lines.
- Smooth on a 120 Hz screen, readable at large text sizes, with VoiceOver labels.

### Non-goals

- Plain terminals (shell sessions) open as before.
- No editing or resuming of past conversations, and no search inside one.

### Decisions

- Protocol §6.6 gets the conversation: `follow`, `chat`, `say`, `stop`, `escape`, `dialog`, `choose` and `attach.fit`.
  The computer reads the transcript and the screen; the phone only draws what it is sent.
- **The list** is a `UICollectionView` (compositional layout, one estimated-height item per row, a diffable data
  source, SwiftUI cells through `UIHostingConfiguration`) wrapped for SwiftUI: UIKit's own scroll physics and a
  predictable offset for paging and for sticking to the bottom.
- **Updates wait while the list is dragged or gliding** and apply the moment it stops. An older page keeps the reader's
  place by anchoring the first visible row; older pages load within 600 pt of the top.
- **Navigation:** a Claude session opens a screen that picks the conversation, or the terminal when the computer's
  Atelier is older than conversations (one quiet line says "The conversation needs a newer Atelier on the computer.";
  the connection remembers per Atelier version). Open Terminal swaps the conversation for the terminal on that same
  screen (the stream keeps following, what was typed stays), so the back arrow and the edge swipe leave the session;
  ··· › Back to Chat swaps back. It opens fitted: it shows the computer's size and leaves it alone until the
  person presses a key there (types, or an arrow, Esc or Tab from the keys) or taps Fit to iPhone. Until then it is only
  looked at: taps and drags stay on the phone (a tap brings the keyboard), as a click or a wheel notch reaching
  full-screen Claude Code would be input, and input takes the size. A drag over its screen, of which the phone holds
  no lines, is still answered: the Fit to iPhone bar lifts once with a light tap and says "Fit to iPhone to scroll"
  until two seconds after the finger lifts (VoiceOver hears it too), and nothing reaches the computer. While the phone
  has the size (a key pressed there, or Fit to iPhone), taps and drags reach the program as in any terminal; once an
  Atelier window takes it back, it is only looked at again. The terminal's own answers to its program are nobody's
  input: full-screen Claude Code turns focus reporting on, and the phone's terminal answers that with a focus report the
  moment it draws the screen. They never take the size, and stay on the phone while it only looks (the window answers
  its program). The person's input takes the size with a `resize` sent first: Atelier takes it on `input` only for
  typing, not for an arrow, Esc, Tab or a wheel notch, and a phone that believed it had the size while the computer kept
  its own drew Claude's redraws, written at the computer's width, in its narrower one. For the same reason a fitted
  snapshot that names the size the phone's attach asked for (an Atelier that doesn't know the terminal's: a tab not
  shown since it started) is followed at once by a `resize` at the phone's view size now, which the phone takes: once
  per attach, and never after the computer has named another size (a late snapshot is old news then). A snapshot at any
  other size (the window's) leaves it looking.
- **After an update of the computer's Atelier** (another `welcome.host.app`), a terminal that keeps the computer's size
  attaches only once a `follow` says whether that version knows `fit`: the conversation's own, or one the connection
  sends to ask (and stops again). A plain attach would resize the computer's window.
- **The header's second line is the session's detail**, as the session bar says it; the list's last row says "Working"
  (or the detail when there is one) with the time since the prompt that started the work: one sent from the phone
  counts from when it was said, until its entry is in. While Claude Code compacts, the row says "Compacting…", with
  the time only when the compaction is part of Claude's work (outside it, the phone knows no start to count from); a
  `/compact` prompt shows above the divider of the compaction it asked for (Claude Code writes it after).
- **Tool rows** of consecutive tool entries draw as one card, folded by default, a tap unfolds the detail. Code blocks
  longer than 30 lines fold to 30 with "Show all N lines"; code and tables scroll sideways.
- **`interrupted`** draws "Interrupted · What should Claude do instead?" under the entry; **`feedback`** draws under the
  rejected tool, visible without unfolding: "You said: …".
- **The composer's pending prompt:** a prompt shows as sending, then sent, and goes away when its entry arrives: a
  prompt entry newer than the last entry shown when it was said, with its words (trimmed, whitespace collapsed) first,
  else the oldest prompt still on its way whatever the words (the computer redacts secrets and cuts long prompts
  short), with any other whose words are in it (Claude Code joins prompts queued while it works). When Claude has
  been done (not running, waiting or starting) for 3 s and a prompt is still sent, its bubble gives way to a notice
  above the composer, "This message didn't show up in the conversation.", until dismissed or its entry comes after
  all. A refusal gives the text back, except the one that leaves it on the computer, which a notice above the bottom
  area says until dismissed or the next send. Leaving the session never loses a prompt: its stream follows on, unseen,
  while one is on its way (until it is in, refused or missing, or the session ends), reading no dialog meanwhile, so
  the session opened again shows it as it was and reads its wait afresh; a notice not dismissed waits for the
  session's next visit. A session's first prompt
  shows at once, in place of "Nothing yet", before Claude Code has written anything.
- **A prompt whose answer didn't come** (timed out, or the link lost after it went) comes back with "It may have
  reached Claude. Look at the conversation before sending it again.": the computer may have typed it already.
- **A card is the conversation's last row and takes the composer's place.** It scrolls with the conversation, so what
  is above it can be read again: it comes into view from its top when it shows while the reader is at the bottom (a
  new page of it too, while it is in view), all of it when it fits, else its top under the bar (the largest text);
  a reader further up stays where they are, and a pill, "Claude needs you", brings it back with a tap while it is
  out of view (in place of "New messages"). While there is no conversation to scroll (a session starting on the
  folder trust dialog), the card stands at the bottom instead, at most 60 % of the screen, scrolling inside itself.
  A plan unfolded stays so while its card scrolls away and back. A field or an amend arms the composer again with a
  placeholder (the field's label; for an amend, "<label>, and tell Claude what to do differently") and a chip to
  cancel. After an answer, while the session still waits, the phone re-reads the dialog every 500 ms, up to 6 times,
  until the question differs, then shows what it read.
- **A refusal shows once, in the card** where the person is looking, not also in the composer.
- **A permission or a plan answered from a phone stays on its card, dimmed and taking no taps, until the computer says
  "This request was answered already"; then no card shows until the request changes**: a card that came back for
  the same request would only fail. Between the pages of a question the card stays and is dimmed until the next
  page, however long Claude Code takes to draw it (read again every 3 s once the re-reads are spent), never the
  terminal's card for that gap.
- **What only the terminal answers** gets a card of its own with "Open the terminal" (fitted): a dialog the computer
  can't read (cut off above a long diff, an unknown screen; the computer's reason, "Answer in the terminal", becomes
  the card's "Answer this one in the terminal"), a question that takes several choices, the folder trust dialog, and
  a slash command's menu, which "Close the menu" also closes from here (Esc on the computer).
- **Terminal style** draws the same rows in Claude Code's monospace: a prompt behind `>` on `bg2`, each reply and call
  behind `⏺` (a call's in its state's colour), what a call came to under `⎿`, Markdown as a terminal prints it (code
  two columns in, tables as padded columns, quotes behind `│ `). A tap still unfolds a call's detail, 48 pt in, an
  edit's diff in the conversation's diff colours. The mark column and the indents grow with the text size, as the
  marks do. The dialog is a card of text rows: the first in the waiting colour, what the entry gives drawn once (a
  command between dashed rules, an edit's diff, the plan in monospace), the dialog's other rows only where they add
  something (what a command is for, the question; never the command again, whole or as the rows it wraps into, nor
  the plan's own rows), and its options to tap, the first under `❯`. The cards only the terminal answers are the
  Conversation style's, in monospace. Identifiers, values and VoiceOver labels are the same in both styles: one
  `entryLabel` builds every entry's, `pendingLabel` a pending prompt's, `CardContent` the card's kind and spoken
  title.
- **Terminal style's "Esc to cancel"** chooses the permission's `amend` option without text (its digit rejects as Esc
  does; `escape` is refused outside menus); **"Tab to amend"** arms that option's text. Both show only on a permission
  with an `amend` option.
- **Terminal style's result lines** are built on the phone from the tool and its summary, as Claude Code words them:
  Read "N lines" becomes "Read N lines"; Write "Wrote N lines"; Edit and MultiEdit "+A −R" "Updated with A additions
  and R removals" (the additions green, the removals red; "Updated" when both are none); Grep and Glob "Found N …";
  Bash with a `detail` its first line plus "… +K lines" when longer; anything else, and every error, the summary
  verbatim. A call turned down with words says `Rejected · "<feedback>"` instead, one Esc stopped says "Interrupted ·
  What should Claude do instead?", and the call the card is about says nothing yet. Edit is named "Update" in this
  style. Conversation style shows the summary as sent.
- **The style** is stored under `claudeSessionStyle` (`conversation` or `terminal`) and read by Settings and the
  screen, so a change applies to screens already open: the list draws every row again and keeps the reader's place
  as it does for an older page.
- **Cards sit on `Aurora.bgFloat`** with the material, like the app's other floating surfaces; Terminal style's
  answer card sits on `bg1` with a hairline in the waiting colour, as a terminal's dialog box.
- **Fake host:** `s-refactor` has a 160-entry conversation of every kind ending in its Bash permission; `s-question`
  asks two questions, then the review page; `s-migrate`'s dialog can't be answered from the phone (it has no plain
  Yes); a Claude session started in `notes` waits on the folder trust dialog; in an idle session a prompt containing
  "steps" leads to a plan approval, one about "untracked" files never gets its entry (Claude works a moment and
  stops), one containing "database" is refused as "Claude asked something meanwhile…" and
  starts a permission, one starting with "/" opens a menu. Switches, among them: `-FakeHostOldAtelier YES`, `-FakeHostProbe YES`, `-FakeHostClaudeLag <ms>`,
  `-FakeHostPromptSignal <name>`, `-FakeHostStartOverSignal <name>`, `-FakeHostOlderPageSignal <name>`,
  `-FakeHostDropOnOlderPage YES` and
  `-ClaudeSessionStyle terminal` (spelled apart from the setting's key: an argument named `claudeSessionStyle` would
  shadow every write Settings makes). UI tests of a Claude session's terminal launch with `-FakeHostOldAtelier YES`.
  `-FakeHostQuestionGap <ms>` draws a question's next page that long after an answer, nothing to read meanwhile.

### Checked on a device

Only a real iPhone can confirm this. Unchecked until the product owner ticks it with the TestFlight build.

- [ ] A long session (hundreds of entries) scrolls at 120 Hz, flicked and dragged, with no hitches in Instruments'
      Hitches template.

## v1.6: the app icon follows the theme

Asked by the product owner: the Home Screen icon should take the colours of the theme the phone wears. On the Mac
only Docsy's themes change Atelier's icon; the owner chose an icon for every theme on the phone.

### Goals

- **Aurora's icon until another is picked** in Settings › Appearance › App icon (always there): any of the eight, or
  "Match theme", which follows the theme the phone wears (the computer's, or its own while customized): a theme
  changed there, or another computer shown, changes it the next time the app is in front.
- **While Settings is open a theme's change waits**, so themes tried there make one change as Settings closes; an
  icon picked there changes at once.

### Decisions

- One icon per theme, drawn by `scripts/theme_icons.py` from the iOS icon's layout: the tile in the theme's two main
  colours, the Λ in its accent, light themes light. Aurora's is each build's primary icon; the other seven ship as
  alternate icons `<primary>-<theme id>`, each build its own family (`AppIconDev-*` for TestFlight, `AppIconLocal-*`
  for Debug). A theme the build has no icon for shows Aurora's.
- Aurora's by default, each change asked for, and Aurora always one tap away: App Review's guideline 4.6 on alternate
  icons.
- iOS confirms each change with a notice of its own; no public API avoids it. So `AppIconFeed` sets the icon only while
  the app is truly in front (not under Face ID or the notice itself), once the wish has held still for a second (a
  look still settling asks once), one change at a time, never to the icon already shown, and tries again after a
  refusal only when the app next comes to the front.
- With the fake host the icon stays put unless a test passes `-AppIconFollows YES`: the notice would cover other
  tests. The icon's own tests put Aurora's back, since the simulators are shared.

## v1.7: images from the phone

Asked by the product owner: a screenshot copied on the phone couldn't be pasted (the chat offered no Paste, the
terminal's did nothing). The owner chose paste and a "+" for Photos, thumbnails in the composer with × to remove,
sent together with the text; and the same paste in the live terminal (protocol §6.2 `image`, `paste`, `say` with
`images`).

### Decisions

- **The composer's field is a text view of our own** (`ComposerField`): SwiftUI's offers Paste for text only. Its
  edit menu offers Paste for a clipboard of images and no text (a screenshot, a photo); with text, the text pastes as
  before (rich text with pictures in it pastes its words). Only a paste the person chose reads the pasteboard, so iOS
  asks nothing; whether it holds images is asked without reading it. "+" opens the Photos picker for as many as
  there is room for. Never more than five; Paste and "+" are for prompts only, so an option of the card that takes
  text shows neither.
- **Images are made ready as they come** (`ImagePreparation`, off the main thread): the long side at most 1568 px
  (Claude's API scales larger ones down anyway), a PNG when it stays within 600 KB (a crisp screenshot), else a JPEG
  from 0.85 down until it is within 1.5 MiB, never past the computer's 2 MiB; a 192 px thumbnail beside it. A photo
  (JPEG, HEIC) skips the PNG try.
- **Send empties the composer at once**, as for words: the prompt's bubble shows its images small, each dim until it
  is on the computer, the one going with a spinner; then `say` names them and the bubble says "Sent". An image that
  doesn't get there stops the prompt before anything is typed, and everything comes back with the reason ("Images
  need a newer Atelier on the computer." from an Atelier older than them). The computer's references live on one
  channel for ten minutes and are used up once their `say` or `paste` went: a send that was refused names the same
  ones again (nothing uploaded twice), one the computer let go ("The image isn't on the computer any more.") is
  uploaded again once without a word, and a new channel starts without any.
- **Prompts are typed in the order they were sent**: a prompt's `say` goes only once every prompt sent before it has
  its own on the way, and a prompt with images keeps its turn until its `say` is answered (it may have to send its
  images again first), so words sent meanwhile come after it. A prompt's images upload in one turn, never
  alternating with another prompt's. A prompt is matched to an entry only while its `say` is on its way; a pending
  prompt keeps its images' thumbnails only, the bytes staying with the send.
- **A prompt with images is never typed twice.** It waits three times as long for its answer (the computer types
  each path and waits for Claude Code to show it). One that went unanswered (timed out, the link lost) comes back
  with "It may have reached Claude…", as words do; sent again, a computer that no longer has its images is proof it
  went: the same words come back, and only a Send after that uploads them afresh.
- **One image at a time per computer, paced** (`UploadPacer`): the relay closes a device that sends more than 4 MiB
  in 10 s, so the images' base64 stays within 3 MiB per rolling 10 s and an image that would pass it waits; each
  counts from the computer's answer, so one that crawled up a slow link can't share a window with the next. It keeps
  to the computer's minute too (20 images, 12 MiB): an image waits rather than be refused. Image requests get three
  times the usual answer time; the base64 is spelled off the main thread.
- **Words Atelier's schema refuses never leave**: a refused message is answered "This message is not one Atelier
  understands.", which the phone reads as an older Atelier. A prompt's line and paragraph separators (U+2028, U+2029)
  become new lines, a byte order mark is trimmed as JavaScript's `trim` does, a prompt of images alone has `text: ""`.
- **In the conversation** Claude Code's `[Image #N]` markers show as chips (a photo and "Image N") in the
  Conversation style, the ones before the words in a row of their own; VoiceOver says "Image N". The Terminal style
  keeps Claude Code's text as it is. A pending prompt is matched to its entry with the markers left out of the words
  and their number counted; a prompt with images is never one Claude Code joined with others.
- **In the live terminal** the Paste key (`UIPasteControl`, following the view's paste configuration), the rail's
  Paste and the edit menu take images too: each is made ready, sent, then pasted; the computer types its path, as
  Atelier's own Paste does. A paste is typing, so at the computer's size it takes the size, as a text paste does;
  keys typed while a paste's images are on their way wait and follow the last one's path. The edit menu's Paste
  takes the clipboard's images alone (a link copied with a picture isn't one). A paste during another waits its turn, at most
  five go from one paste (the pill says so). A pill over the terminal says "Pasting the image…", or for a few
  seconds why it didn't go.
- **UI tests never touch the real pasteboard** (a simulator can share the Mac's) nor the Photos picker (out of the
  app's process): `-FakeClipboardImages <n>` makes a paste find n fixture images and no text, `-FakePhotoPicks <n>`
  makes "+" add n; `-FakeHostPredatesImages YES` is an Atelier older than images. The fake host keeps each image's
  reference per channel and terminal, writes a say's images as `[Image #N] ` markers (its own counter per
  conversation) before the words, and types `/tmp/atelier/pasted-N.png` for a paste. It refuses a `say`, `image` or
  `paste` exactly as Atelier's strict schemas do (an unknown field, `images: []`, blank words beside images), so a
  phone that drifts from them fails its own tests.
- **The field's placeholder** shows only while it is empty, text set from code (a draft brought back) included, and
  wraps whole at large text sizes, the field growing for it; when the keyboard leaves the composer too little room,
  the field takes the room it is given and the placeholder's lines are cut short with "…". At accessibility text sizes "+" has a row of its own
  above the field (with the thumbnails): beside the field and Send it left the field too narrow for a word.

## v1.8: a session's context and usage in its conversation

Asked by the product owner: inside a conversation nothing said how much context the session used, nor how much of its
account's limits were gone.

### Decisions

- Only what the computer already sends: the session's `contextPct`, `model`, `account` and `cost`, and `usage`. No
  protocol change. What fills the context (Atelier's Context Usage sheet) was left for later: it needs the computer to
  analyse the session each time.
- A ring beside ··· in the conversation's bar, the session's context (amber from 80%, empty while unknown). A tap opens
  "Context and usage": the context with the model, the limits of the account the session runs as (the one it names,
  else the default one; none while the computer hasn't listed it, never another account's), and its lines and cost,
  at API prices, as Atelier's session panel shows them.

## v1.9: what fills a session's context

Asked by the product owner after v1.8: the ring says how full the context is, not what fills it. "Context and usage"
now asks the computer, as Atelier's own Context Usage sheet does (protocol §6.2 `context`).

### Decisions

- **The computer analyses a private copy of the session** (nothing sent to Claude, nothing saved, no usage spent), a
  few seconds, longer while MCP servers connect; the card shows its steps. It answers names and token counts only:
  memory files by file name, servers by name with the number of their tools loaded, never a path or a config.
- **Analysed on opening the sheet**, again once the last report is 5 minutes old, and with ↻; never twice at once,
  never while the computer is away. A refresh keeps the last report in view; each session's last report stays while
  the app runs (`ContextAnalysis`, one per session on its connection).
- **The card**: a bar of the whole window, each group in its color (`--ctx-*`, as Atelier's sheet; Messages and System
  darker on light themes), the auto-compact buffer at its end; then the five groups largest first, each opening on
  what it is (Atelier's own hint) and its parts.
- **An older Atelier** answers "not understood": the card says to update Atelier on the computer and offers no retry.
- UI tests: `-FakeHostContextLag <ms>` slows the fake's analysis, `-FakeHostPredatesContext YES` is an older Atelier.
  The fake's report follows each session's context percentage, so the bar agrees with the ring.

## v1.10: what runs in a session's background

Asked by the product owner: a session could look idle in its conversation while a shell or a subagent still worked.

### Decisions

- Step A, phone only: a pill of its own right above the composer (the owner's choice over the title) with the work
  chip's counts and the next wake-up, grey once only items past their cap remain; the same chips in the live terminal's
  bar, in place of the subagents-only chip.
- Step B, with Atelier: the computer sends `background`, each item as its Background popover lists it (protocol §6.1).
  A tap on the pill, or on the terminal bar's chips, opens "Background": agents each with what they launched, shells,
  monitors, tasks, then the wake-ups; each row says what it is (its command in the code font), how it runs (waiting on
  its shell, past 30 min, a watcher, a server and its ports) and for how long, or a wake-up's next time. View only: no
  output, no stopping from the phone. With an older Atelier the pill shows the counts and isn't a button.

## v1.11: a quick new session

Asked by the product owner: starting a session meant three lists in the New session sheet (project, place, account)
and four to six taps, with a weak preselection.

### Decisions

- No protocol change: `create` already takes the project, kind, place and account.
- **A head's "+"** (a window, workspace or activity) starts a Claude session there at once; a window with workspaces
  starts in its workspace in front. The "+" spins until the computer answers, a second tap meanwhile starts nothing,
  and the session opens with its spark only if the person stayed, as from the sheet; a refusal is a toast with the
  computer's words. Held, it offers New Session (with the account a tap uses), New Session as each other account, New
  Terminal, More Options… (the sheet for that place), then New Workspace… or New Activity….
- **The bar's "+"** opens the sheet already filled; held, it keeps its menu (New Session, New Terminal, New
  Workspace…, Open Window). The sheet shows the place and the account as two rows, each saying why it was chosen and
  opening its picker inside the sheet; then Start ("Start in <place>"), and up to three other recent places as pills
  that start at once. A refusal shows right under Start, above the pills, and is said aloud.
- **The place**: one given (a link, More Options…) wins; then where the person was last, if it still exists in an
  open window; then the first open window and its workspace in front. Once shown it holds still while the sheet is
  open: a session elsewhere answering never moves a pill under a tap.
- **The account**: the one every Claude session of that place shares, when it isn't the default ("like the other
  sessions here"); else the default. One picked by hand stays when the place changes. Places are read as the sidebar
  arranges them, Atelier's Activities switch included. The accounts come with `usage`, after the state: until they
  do, a Claude session waits for them as a link's does, and for as long at most (the link's wait), so it never starts
  on the default account for want of a list. A head's "+" spins meanwhile; the sheet's Start and pills wait. A
  terminal never waits.
- **Near the limit** (90% or more of the chosen account's 5 hours, another account under 90%): an amber line with
  "Use <other>". The account never changes by itself.
- **Where the person was last** is this phone's own memory, the last 8 places per computer, kept like the list's
  folds: each session opened on the phone, and each one started from it once the computer created it. It is written
  only when it changes: a write as each session opened delayed taps during the split's selection glide. Unpairing a
  computer forgets its places, with its look.
- UI tests: `-FakeHostWorkFiveHour <pct>`, `-FakeHostOneAccount YES`, `-FakeHostRefusesCreate YES`.

## v1.12: Allow and Deny on notifications

Asked by the product owner: answer a permission request from its notification, through Face ID as from a widget.

### Decisions

- Atelier adds the state's `wait` key to a `waiting` notice whose request a row can answer (protocol §7); every
  other notice, and every notice from an older Atelier, has none and shows no buttons.
- The extension sets the `answer` category (Allow, Deny; both `.foreground`) on such a notice, registering it first
  so the buttons show before the app has run since an update; the app registers it at launch too.
- Allow or Deny follows `atelier://answer` with that key, as a widget's does (`PushInbox.answerLink`): the link waits
  for the app lock and the computer's fresh state, then the notification's session opens with the confirmation of
  that very request over it. A plain tap is unchanged.
- UI tests: `-NotificationActionAtLaunch allow|deny|open` delivers the fake world's notice as the extension leaves
  it; `scripts/push-check.sh --answer` presses a real banner on the simulator (its payload names the category, since
  `simctl push` skips the extension).

### Checked on a device

- [ ] A real push about a permission shows Allow and Deny when pressed.
- [ ] Allow from the Lock Screen: the phone's unlock, then Face ID once for that request, then the answer.

## v1.13: a session's changes

Asked by the product owner: see from the phone what a session changed, read-only, filtered as the computer's Changes.

### Decisions

- Owner's rulings: no commit or push from the phone, no comments on lines; scopes as on the computer (this session, its
  activity, its workspace, the whole project), and every opening starts on this session.
- The computer sends counts in `state` (`Session.changes`, `Project.changes`, open windows only), the project's files
  on `changes` (opaque keys, never a path from the phone) and one file's hunks on `diff`; the phone scopes the list
  itself from `layout`, with the computer's rules (a session placed elsewhere only through `members`).
- Ways in: a files pill beside the background chips above the composer, ··· › Changes in Claude sessions, a files
  button on each To review row (online only). The sheet has its own list → file navigation; previous/next follow the
  list as shown (repositories in order).
- Removed lines carry no number, so the column always reads upward; a deleted file's lines keep their old numbers.
- Automatic re-reads are spaced 3 s (the computer's budget is 20 a minute) and always read the last change; a `busy`
  is tried once more. Right after a window opens the computer answers `busy` "still reading" and the phone waits.
- UI tests: `-OpenChangesAtLaunch <session>`, `-FakeHostChangesOlderAtelier`, `-FakeHostChangesClosed`,
  `-FakeHostChangesGone <key>`, `-FakeHostChangesCut`, `-FakeHostChangesOpening <n>`,
  `-FakeHostChangesDiffFailAfter <n>`, `-FakeHostAwaySignal <name>`.

## Unpairing tells the computer

Reported by the product owner: after Unpair on the phone, the computer kept the phone in its list and kept sending it
notifications, which showed only the relay's "A session needs you" (the phone had forgotten their key).

### Decisions

- The phone tells the computer with `unpair` (protocol §6.2 "Unpairing on the device"); the computer removes it as
  Settings › iPhone's Remove does, push registration included.
- The farewell goes on a connection of its own (`AppModel.owe`), never listed, whose welcome never saves the computer
  back. Until the computer hears it, the phone keeps only that pairing's record, in a Keychain service of its own
  (`dev.useatelier.ios.farewells`), so an older build can't list it again. Its look, places and push key go at once.
- It is said again whenever the app is in the foreground, and ends on `ok`, on 4401 or `denied` (removed there
  already), on another host key (identity reset), or after 30 days. Forget on a computer that removed the phone, or
  whose identity changed, leaves no farewell.
- An Atelier from before `unpair` answers "not understood": the phone sends `push` with a null token instead, so the
  notifications stop, and that computer keeps listing the phone until it is removed there.
- Between the unpairing and the farewell, while the app stays closed, the computer's notifications still arrive with
  the relay's generic text: only an extension with Apple's filtering entitlement may drop a notification.

### Checked on a device

- [ ] Unpair while the computer is online: its Settings › iPhone no longer lists the phone, and no notification comes.
- [ ] Unpair while the computer is asleep: once it is awake and the app is opened, the same.
