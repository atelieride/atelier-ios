# Changelog

Release notes for Atelier for iPhone, one `## <build>` section per TestFlight build, newest first. The app ships this
file: after an update it shows the builds since the one last opened ("What's new"), and Settings › About › What's New
shows the recent ones. `scripts/testflight.sh` refuses an upload whose newest section isn't its build number (the
commit count of HEAD).

Each change is a bullet, `**what**` first. A change whose computer side isn't in an Atelier release yet starts with
`[Atelier > <the last release without it>]`: the app marks it until the computer runs a newer Atelier.

## 359

- **Voice mode hears you on an iPhone again**: the voice screen could say it was listening and never react, because the
  microphone kept closing and opening again every couple of seconds, too briefly to catch a sentence. It now stays open
  while you talk.

## 354

- **Voice mode hears microphones with several channels**: with some microphones voice mode could look like it was
  listening, its level moving, while no words ever came. It now takes the sound from the microphone's first channel, the
  one the level shows.

## 353

- **A message sent from the phone no longer disappears**: leave the session right after Send and the message is still
  there when you come back, marked Sent until it shows in the conversation; if it never does, the notice that says so
  waits for you there. In a new session the first message shows at once, no longer hidden behind "Nothing yet".
- [Atelier > 0.2.0-beta.39] **Long messages show in the conversation**: a message of three lines or more sent from the
  phone now shows in the conversation as you wrote it. Before, it reached Claude but never showed up on the phone.

## 352

- [Atelier > 0.2.0-beta.38] **Unpairing removes the phone from the computer too**: Unpair in Settings now also takes
  this phone off the computer's list, as soon as the computer can be reached, so the computer stops sending it
  notifications. Before, the phone stayed listed there and kept getting "A session needs you" it could no longer
  open. With an older Atelier on the computer, the phone stops its notifications and stays listed.

## 351

- **Talk with a session**: in a Claude session's ··· menu, Talk starts voice mode with the phone as its ears and
  mouth: speak, and the session answers aloud in the voice chosen on the computer. What you say turns into text on the
  phone. The screen shows your words and the reply, a question's or a permission's choices to tap, and Mute (hold it
  to talk while muted) and End; voice mode goes on with the phone locked, from a Live Activity. Needs iOS 26, and voice
  mode turned on on the computer (Settings › Voice).

## 317

- **Try without a computer**: on the welcome, "New to Atelier?" opens the whole app on a made-up computer, with a
  Demo bar that gives a hint at a time and Exit to leave it; nothing in it is real or leaves the phone. Beside it, Get
  Atelier opens the site, and Send the link sends Atelier's download link to your computer.

## 313

- **Ready for the App Store**: the app now also comes as "Atelier", the App Store app, with the plain icon and its own
  pairing, beside the TestFlight app. Nothing else changes.

## 308

- **Select text in the conversation**: press and hold a word to select it, then drag the handles to take more, across
  paragraphs too. Copy takes the words as plain text, so a command pastes cleanly into a terminal; Copy Message takes
  the whole message as Claude wrote it. Replies, code, tables, changes, your prompts and Claude's questions all
  select, in both styles. A tap still opens a link, and scrolling never selects.

## 274

- **The "+" of an activity opens New session**: tap the "+" of a window, workspace or activity and New session opens
  already on that place, ready to start, with the account still yours to change. Hold the "+" to start at once, as
  before.
- **Name a session as you start it**: New session has a name field. Leave it empty for the automatic name; the
  keyboard comes up only when you tap it, and Return starts.
- **The likeliest account**: New session picks the account most sessions in that place use; in an empty activity,
  the one its workspace's sessions use.

## 272

- [Atelier > 0.2.0-beta.37] **Allow or Deny from the notification**: when a session asks for a permission, press and
  hold its notification for Allow and Deny. Either opens Atelier on that session and asks Face ID for that very
  request; if it was already answered on the computer, nothing is sent and the app says so.
- [Atelier > 0.2.0-beta.37] **See what a session changed**: a pill above the message box ("3 files +52 −6") opens the
  files the session changed, with their added and removed lines. Tap a file to read its changed lines; the arrows at
  the bottom go to the next one. Also from ··· › Changes and from the files button in To review.
- [Atelier > 0.2.0-beta.37] **Filtered as on the computer**: this session (always first), its activity, its workspace or
  the whole project. Read-only: to commit or change something, ask Claude.

## 252

- **One tap starts a session**: the "+" of a window, workspace or activity starts a Claude session there at once, on
  the account its sessions already use. Hold it for another account, a terminal or more options.
- **New session comes up already filled**: the "+" at the top opens it on where you were last and on the right
  account, each saying why. Change either with one tap, or start right away in one of your recent places.
- **A warning near the limit**: when the chosen account has used 90% of its 5 hours, the sheet says so and switches to
  another account with one tap.

## 245

- **The accounts row counts the week too**: folded, it names the account closest to a limit, whether its 5 hours or
  its week, and says "week" when it is the week.
- **Popups fit the screen**: a counter's popup shows all its sessions when there is room, and scrolls on a small
  phone instead of running off the screen.
- **Small touches**: an account at its limit says so to VoiceOver, a reset a week away reads "next Thursday", and
  under Reduce Motion the accounts' rings fade in without sliding.

## 243

- **A control center on the home**: under the computer's name, three counters say how many sessions need you, are
  working, or wait to be reviewed. A tap opens them by the counter: answer a permission right there, or tap a session
  to open it. It takes the place of the "waiting for you" banner.
- **Every Claude account at a glance**: the accounts fold into one row that names the one closest to its limits. Open
  it for a usage ring per account; a ring shows that account's limits, when they reset and the sessions running on it.

## 236

- **Closing asks beside the row**: the question that confirms closing a session or a terminal now points at its row,
  no longer at the top of the list.

## 231

- **The context ring stays lit**: with little context used, the ring beside ··· is a faint violet ring around its
  filled part, no longer a grey ring that looked switched off. It is grey only while the context isn't known yet.
- [Atelier > 0.2.0-beta.36] **Twelve window colors**: windows and workspaces can wear four more colors, and every
  color is easier to tell from the others, as on the computer.

## 227

- **Sending no longer freezes the chat**: a message sent while Claude worked with shells or agents in the background
  could leave the app stuck until it was closed. It stays responsive now.
- **Windows stand out on the sessions list**: a window's name sits on a band of its project's color, above its
  workspaces, and dots on the list now mean only states.
- **Projects by their color**: in a session's header and in the New session, answer, move and place sheets, a project
  is its name in its color, with no dot beside it.

## 222

- **What's new**: after an update the app shows what changed since the build you had, so you know what to try.
  Settings › About › What's New shows it again.
- [Atelier > 0.2.0-beta.36] **What runs in the background**: tap the background pill above the composer, or the chips
  in a live terminal's bar, to see each shell and agent, what it is and since when.

## 217

- [Atelier > 0.2.0-beta.36] **What fills the context**: Context and usage (the ring beside ···) shows what fills the
  session's context, as the computer counts it: system prompt, tools, MCP servers, memory files, skills and messages.

## 216

- **The background in the conversation**: a pill above the composer counts the shells and agents running in the
  session's background, and its next wake-up, so a session that looks idle shows it is still working.

## 214

- [Atelier > 0.2.0-beta.36] **Images to Claude**: paste images, or pick them from Photos with the composer's +, in the
  conversation and in a live terminal.
- **The context at a glance**: a ring beside ··· shows how full the session's context is, amber from 80%. Tap it for
  the model, the cost and the limits of the session's Claude account.
- **Claude's questions scroll with the conversation**, and a "Claude needs you" pill brings the card back when it's out
  of view.
- **A ring goes round Stop** while Claude works.
- **The app icon follows the theme**: Settings › Appearance › App icon, Match theme or any of the eight.
