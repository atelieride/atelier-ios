import CryptoKit
import Foundation
import notify
import Observation

/// An Atelier that lives inside the app (Debug builds only): it speaks the protocol's application layer (§6) so
/// UI tests, previews and demos run without a relay or a computer. Messages still go through the JSON coding of
/// the real ones. The world is fictional (`FakeWorld`), and holds one of everything the sidebar can show. Its Claude
/// sessions are conversations too (`FakeConversation`): a fake Claude answers prompts, asks permissions and
/// questions, writes plans and opens menus.
///
/// Pairing codes steer the outcome: `DENY…` is declined, `EXPD…` expired, `0000…` unknown to the relay, `PEND…`
/// waits for a computer that never comes; any other code is allowed.
@MainActor
public final class FakeHost {
    public struct Options: Sendable {
        /// Delay before the "relay" answers.
        public var latency: Duration = .milliseconds(250)
        /// How long the "person at the computer" takes to allow or deny a pairing.
        public var approvalDelay: Duration = .milliseconds(1600)
        /// After attaching to "dev server", the "Mac window" takes the size back, to show "Fit to iPhone".
        public var windowTakesSize = true
        /// How long after answering a change to its places the "Mac window" sends the project's new layout, as a real
        /// one does once it has applied the change.
        public var layoutLag: Duration = .milliseconds(150)
        /// The computer never comes to the relay (asleep): a paired device waits for it for good. Pairing isn't
        /// affected.
        public var unreachable = false
        /// How long after the first `state` the accounts' `usage` comes (a real host may read the limits later).
        public var usageLag: Duration = .zero
        /// How long the "Mac" takes to start a session before it answers `created`.
        public var createLag: Duration = .zero
        /// The name of a Darwin notification: with one, each create is answered (`created`) only once it is posted
        /// (`notify_post`), so a UI test lets a slow computer answer once it has the screen it watches. The host posts
        /// `<name>.held` as it holds a create: the request has gone out (a link's shows nothing while it is out).
        public var createSignal: String?
        /// How long after answering `created` the new session shows in the state: a computer whose next state comes
        /// late (its terminal can be opened meanwhile).
        public var createdStateLag: Duration = .zero
        /// The "Mac" refuses every new session, saying why, as Atelier does when it can't start one.
        public var refusesCreates = false
        /// The Work account's 5-hour use, in percent, instead of 82: an account near its limit.
        public var workFiveHour: Double?
        /// One Claude account only, the default one: nothing runs as another.
        public var oneAccount = false
        /// Claude sessions draw as Claude Code's full-screen renderer does, tracking the mouse.
        public var fullScreenClaude = false
        /// A wake-up and an account's limits fall due seconds after the start (`FakeWorld`'s `dueSoon`).
        public var dueSoon = false
        /// Six Claude accounts, one at its 5-hour limit (`FakeWorld`'s `manyAccounts`).
        public var manyAccounts = false
        /// Every window closed on the "Mac": the phone lists none.
        public var noWindows = false
        /// The "Mac"'s switches: Workspaces in every project, Activities inside workspaces. Only it turns them on.
        public var workspacesEverywhere = false
        public var activities = true
        /// The "Mac"'s project colors (its Settings › Appearance). Off, every project comes without one (`color`
        /// nil), as a real one sends them then.
        public var projectColors = true
        /// Extra wait before the first answer, so a UI can be seen while it still says "Connecting…".
        public var connectDelay: Duration = .zero
        /// Changes the world makes by itself once its first `state` has gone out, to watch the app react.
        public var script: Script?
        /// How long after the first `state` the script's first change comes.
        public var scriptDelay: Duration = .seconds(2)
        /// The name of a Darwin notification: with one, `scriptDelay` counts from when it is posted (`notify_post`)
        /// rather than from the first `state`, so a UI test starts the script once it has the screen it watches,
        /// however long its launch took.
        public var scriptSignal: String?
        /// The "Mac"'s look: Atelier's own themes (`FakeLook`), wearing this one; nil sends none, as an Atelier from
        /// before looks. Its terminals are the phone's own, so the screens tests know stay as they were.
        public var theme: String? = "aurora"
        public var terminalColors: TerminalColors = .theme
        /// The computer's Atelier knows conversations (protocol §6.6). Off, it is older than them: every conversation
        /// message, and an `attach` with `fit`, is answered "This message is not one Atelier understands.", and the
        /// sessions carry no `ask`.
        public var conversations = true
        /// How long the fake Claude works on a prompt.
        public var claudeLag: Duration = .milliseconds(900)
        /// How long an older page of a conversation takes to come.
        public var olderPageLag: Duration = .milliseconds(600)
        /// How long after a prompt's `ok` the transcript has its entry, so a phone shows it pending a moment.
        public var promptLag: Duration = .milliseconds(300)
        /// The name of a Darwin notification: with one, a prompt's steps wait for it instead of `promptLag` and
        /// `claudeLag`. Each post (`notify_post`) lets the next step go: the transcript writes the prompt's entry, then
        /// Claude replies. A UI test holds each phase on screen for as long as it looks at it.
        public var promptSignal: String?
        /// s-refactor's conversation has one more reply right after its overview: every Markdown construct the
        /// conversation draws, in one entry (a UI test selects and copies text from it). The transcript keeps its
        /// length: the middle's filler is one step shorter.
        public var richReply = false
        /// s-flaky's conversation ends with one more reply: a code block of 40 lines, which the conversation folds at
        /// 30 (a UI test shows the rest and selects it).
        public var longCode = false
        /// The name of a Darwin notification: once s-refactor's conversation is followed, posting it replaces that
        /// conversation with another, as `/clear` on the computer does. A UI test posts it once its reader is in place.
        public var startOverSignal: String?
        /// The name of a Darwin notification: with one, an older page of a conversation waits for it rather than
        /// `olderPageLag`, so a UI test sees where the reader is before the page comes in.
        public var olderPageSignal: String?
        /// How long a question's next page takes to show once a page is answered (no dialog reads meanwhile), as
        /// Claude Code takes a moment to draw it.
        public var questionGap: Duration = .zero
        /// The network drops while the first older page asked for is on its way: the page never comes, the link ends
        /// as a lost connection does, and the phone connects again by itself.
        public var dropOnOlderPage = false
        /// The computer's Atelier takes images from the phone (`image`, `paste`, `say` with `images`). Off, it is
        /// older than them: `image` and `paste` are answered "This message is not one Atelier understands.".
        public var images = true
        /// The computer's Atelier analyses what fills a session's context (`context`). Off, it is older than that:
        /// `context` is answered "This message is not one Atelier understands.".
        public var contextUsage = true
        /// How long an analysis takes, its steps spread over it.
        public var contextLag: Duration = .milliseconds(1200)
        /// The computer's Atelier shows a project's changed files (`changes`, `diff`, and `changes` counts in `state`).
        /// Off, it is older than that: the counts are left out and both requests are answered "This message is not one
        /// Atelier understands.".
        public var changes = true
        /// The project's window is closed on the "Mac" while the phone asks: `changes` and `diff` are refused `invalid`
        /// "Open this project's window on the computer to see its changes.", though `state` still carries the counts.
        public var changesClosed = false
        /// `changes` and `diff` fail for a reason that says nothing about the changes themselves.
        public var changesFail = false
        /// How long `changes` takes to answer.
        public var changesLag: Duration = .zero
        /// A listed file committed between the list and the tap: its `diff` is refused `not-found`, and once it has
        /// been, the lists leave it out.
        public var changesGone: String?
        /// refresh.ts's diff is 2000 added lines and `cut`, as the computer sends a file over its line cap.
        public var changesCut = false
        /// That many `changes` are answered; every one after fails, as a dropped read does.
        public var changesFailAfter: Int?
        /// That many `diff` are answered; every one after fails, as a dropped read does.
        public var changesDiffFailAfter: Int?
        /// The next that many `changes` and `diff` (in all) are refused `busy` "Atelier is still reading this
        /// project's changes.", as a window that just opened answers before git has read its repositories.
        public var changesReading = 0
        /// p-aurora's window opens only with the phone's Open Window: until then `changes` and `diff` are refused as
        /// `changesClosed` does; then its first that many are answered as `changesReading` says.
        public var changesOpening: Int?
        /// The next that many `changes` are refused `busy` "Too many requests; try again in a moment.", as past the
        /// computer's budget.
        public var changesBusy = 0
        /// The name of a Darwin notification: each post sends the "Mac" away (asleep: every link says it is offline,
        /// and nothing reaches it) or brings it back (online again, its welcome and state sent once more).
        public var awaySignal: String?
        /// The Atelier version `welcome` names.
        public var atelierVersion = "2.4.0"
        /// The computer offers voice mode (`features.voice`): set up, and on in its Settings. Off, a `voiceStart` is
        /// answered `unsupported`.
        public var voice = false
        /// How long a voice whose phone's channel dropped waits for it to come back before it ends.
        public var voiceAway: Duration = .seconds(30)
        /// The person at the computer starts voice mode there this long after the phone took it.
        public var voiceTakeover: Duration?
        /// The first sentence's reply asks a permission, answered by voice or a tap.
        public var voiceAsks = false
        /// Replies come as audio the computer made (`play`), not in the phone's own voice (`say`).
        public var voicePlays = false
        /// The name of a Darwin notification: each post (`notify_post`) drops every channel, as a lost network does,
        /// so a UI test sees the app reconnect.
        public var dropSignal: String?
        /// The computer's Atelier removes a device that unpairs itself (`unpair`). Off, it is older than that: `unpair`
        /// is answered "This message is not one Atelier understands.".
        public var deviceUnpair = true
        public init() {}

        public enum Script: String, Sendable {
            /// "Snapshot tests for rows" finishes, unread; 2 s later "Rate limits per room" asks a question.
            case states
            /// The "Mac" changes its theme to Daylight, a light one, while the phone shows it.
            case daylight
        }
    }

    /// The size of the Atelier window that shows each Claude session on the "Mac".
    static let macWindow = TerminalSize(cols: 118, rows: 34)

    /// Whether a device's input types something, as Atelier decides when it takes the size for it: text, a paste,
    /// Enter, Shift+Enter (ESC CR), Backspace, Ctrl+C. Escape sequences (keys like the arrows, focus and mouse reports,
    /// the terminal's answers), Esc, Tab and other control keys don't.
    static func typesSomething(_ text: String) -> Bool {
        let codes = text.unicodeScalars.map(\.value)
        var i = 0
        while i < codes.count {
            let code = codes[i]
            if code == 0x1b {
                // A paste's start (ESC [ 200 ~) or Shift+Enter.
                if codes[i...].starts(with: "\u{1b}[200~".unicodeScalars.map(\.value)) { return true }
                if i + 1 < codes.count, codes[i + 1] == 0x0d { return true }
                i = Self.escapeEnd(codes, at: i)
                continue
            }
            // Enter, Ctrl+C, Backspace, Delete, or a character (C1 controls aside).
            if [0x0d, 0x03, 0x08, 0x7f].contains(code) || (code >= 0x20 && !(0x80...0x9f).contains(code)) { return true }
            i += 1
        }
        return false
    }

    /// The index after the escape sequence that starts at `i`: a CSI to its final byte, SS3 and its key, an OSC, DCS
    /// or APC string to its BEL or ST, ESC and one key (Alt+key) otherwise.
    private static func escapeEnd(_ codes: [UInt32], at i: Int) -> Int {
        guard i + 1 < codes.count else { return codes.count }
        switch codes[i + 1] {
        case 0x5b: // [
            var j = i + 2
            while j < codes.count {
                let code = codes[j]
                j += 1
                if (0x40...0x7e).contains(code) { break }
            }
            return j
        case 0x4f: // O
            return min(codes.count, i + 3)
        case 0x5d, 0x50, 0x5f: // ] P _
            var j = i + 2
            while j < codes.count {
                if codes[j] == 0x07 { return j + 1 }
                if codes[j] == 0x1b, j + 1 < codes.count, codes[j + 1] == 0x5c { return j + 2 }
                j += 1
            }
            return j
        default:
            return i + 2
        }
    }

    /// Atelier's limits: workspaces per project, activities per workspace.
    static let maxWorkspaces = 20
    static let maxActivities = 20

    public static let roomId = "FakeRoom_FakeRoom_FakeRoom_FakeRoom_Atelier"
    public let name: String
    public let hostKey = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
    public var options: Options

    private(set) var projects: [Project]
    private(set) var sessions: [Session]
    private(set) var resumables: [Resumable]
    private(set) var layouts: [String: Layout]
    private(set) var accounts: [Account]
    /// What `push` registered last; nil after an unregistration.
    public private(set) var pushRegistration: PushRegistration?
    /// How many devices unpaired themselves (`unpair` answered `ok`).
    public private(set) var unpaired = 0
    /// The messages received, for a UI test to read off the app.
    public let log = FakeHostLog()
    /// Each Claude session's conversation.
    var chats: [String: FakeChat] = [:]
    /// `startOverSignal` is awaited, or has replaced s-refactor's conversation already.
    var startOverScheduled = false
    /// `dropOnOlderPage` has dropped its link already.
    var droppedOnOlderPage = false
    /// How many `changes` were answered with a list (`changesFailAfter`).
    var changesAnswered = 0
    /// `changesGone`'s diff has been refused: the lists leave it out from then on.
    var changesGoneRefused = false
    /// How many `diff` were answered with lines (`changesDiffFailAfter`).
    var diffsAnswered = 0
    /// How many `state` messages went out to the links, and that number when each `changes` was asked: a test reads
    /// whether the last count it changed was read.
    private(set) var stateVersion = 0
    var changesAskedAt: [Int] = []
    /// The "Mac" is away (`awaySignal`).
    private(set) var away = false
    /// The last number given to each kind of request's `ask` ("a-plan-1"…).
    var askCounts: [String: Int] = [:]
    /// The wait the "Mac" really has for a session whose row hasn't caught up with it yet.
    private var currentWaits: [String: String]
    private let noPlainYes: Set<String>
    var terminals: [String: FakeTerminal] = [:]
    /// Voice mode, while it is on.
    var voice: FakeVoice?
    private var links: [WeakLink] = []
    private var nextSession = 100
    /// Counts the images the phone handed over, for their references and file names.
    var nextImage = 0
    private var nextPlace = 100
    /// The script plays once, from the first `state` any link sends.
    private var scriptStarted = false

    private struct WeakLink { weak var link: FakeHostLink? }

    public init(name: String = "Studio Mac", options: Options = Options()) {
        self.name = name
        self.options = options
        let now = Date().timeIntervalSince1970 * 1000
        let world = FakeWorld(now: now, dueSoon: options.dueSoon, manyAccounts: options.manyAccounts)
        projects = (options.projectColors ? world.projects : world.projects.map { project in
            var colorless = project
            colorless.color = nil
            return colorless
        }).map { project in
            var shown = project
            if options.noWindows { shown.open = false }
            // A project without an open window has no changes to count, and an older Atelier counts none.
            if options.noWindows || !options.changes { shown.changes = nil }
            return shown
        }
        var listed = world.sessions, ended = world.resumables, claudeAccounts = world.accounts
        if !options.changes {
            for index in listed.indices { listed[index].changes = nil }
        }
        if options.oneAccount {
            claudeAccounts = claudeAccounts.filter(\.isDefault)
            for index in listed.indices { listed[index].account = nil }
            for index in ended.indices { ended[index].account = nil }
        }
        if let pct = options.workFiveHour, let work = claudeAccounts.firstIndex(where: { $0.id == "a-work" }) {
            claudeAccounts[work].fiveHour?.pct = pct
        }
        sessions = listed
        resumables = ended
        layouts = world.layouts
        accounts = claudeAccounts
        currentWaits = world.staleWaits
        noPlainYes = world.noPlainYes
        for session in sessions {
            terminals[session.id] = FakeTerminal(session: session, projectName: projectName(session.project),
                                               fullScreen: options.fullScreenClaude)
            guard session.claude else { continue }
            let refactor = session.id == "s-refactor"
            let dialog: FakeDialog? = switch session.id {
            case "s-refactor": FakeConversation.refactorPermission
            case "s-question": FakeConversation.questionPage(0, entry: 4)
            default: nil
            }
            chats[session.id] = FakeChat(
                key: "c-\(session.id)",
                entries: refactor
                    ? FakeConversation.refactor(now: now, richReply: options.richReply)
                    : FakeConversation.short(for: session, now: now, longCode: options.longCode),
                dialog: dialog, readTarget: FakeConversation.readTarget(project: session.project))
        }
        if let signal = options.dropSignal {
            var token: Int32 = 0
            notify_register_dispatch(signal, &token, .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dropLinks() }
            }
        }
        if let signal = options.awaySignal { listenAway(signal) }
    }

    /// Each post of `signal` sends the "Mac" away or brings it back.
    private func listenAway(_ signal: String) {
        var token: Int32 = 0
        notify_register_dispatch(signal, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.toggleAway() }
        }
    }

    /// The "Mac" goes away (asleep: its links say it is offline) or comes back (online, its welcome and state again).
    func toggleAway() {
        away.toggle()
        for entry in links {
            if away { entry.link?.goAway() } else { entry.link?.comeBack() }
        }
    }

    private func projectName(_ id: String) -> String {
        projects.first { $0.id == id }?.name ?? "project"
    }

    /// What Atelier says in the handshake: nothing of itself (`welcome` names it).
    var hello: HostHello { HostHello(name: "") }

    func register(_ link: FakeHostLink) {
        links.removeAll { $0.link == nil }
        links.append(WeakLink(link: link))
    }

    // MARK: Host messages

    private struct StatePayload: Encodable {
        let t = "state"
        let projects: [Project]
        let sessions: [Session]
        let resumables: [Resumable]
        let features: HostFeatures
    }

    private struct LayoutPayload: Encodable {
        let project: String
        let layout: Layout?

        private enum CodingKeys: String, CodingKey { case t, project, layout }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode("layout", forKey: .t)
            try c.encode(project, forKey: .project)
            // null, not absent: Atelier never showed that project with iPhone access on.
            try c.encode(layout, forKey: .layout)
        }
    }

    private struct UsagePayload: Encodable {
        let t = "usage"
        let accounts: [Account]
    }

    /// `look`: the look's own fields beside `t`.
    private struct LookPayload: Encodable {
        let look: ComputerLook
        private enum Key: String, CodingKey { case t }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: Key.self)
            try c.encode("look", forKey: .t)
            try look.encode(to: encoder)
        }
    }

    static func encode(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try! encoder.encode(value), as: UTF8.self)
    }

    var stateJSON: String {
        let features = HostFeatures(workspacesEverywhere: options.workspacesEverywhere, activities: options.activities,
                                    voice: options.voice)
        // An Atelier older than conversations has no `ask` to send.
        let listed = options.conversations ? sessions : sessions.map { session in
            var session = session
            session.ask = nil
            return session
        }
        return Self.encode(StatePayload(projects: projects, sessions: listed, resumables: resumables, features: features))
    }

    /// What follows the first `state`: each project's layout, then (`usageJSON`) the accounts' usage.
    var layoutsJSON: [String] {
        projects.map { Self.encode(LayoutPayload(project: $0.id, layout: layouts[$0.id])) }
    }

    var usageJSON: String { Self.encode(UsagePayload(accounts: accounts)) }

    /// The look message, when this "Mac" sends one.
    var lookJSON: String? {
        options.theme.map { Self.encode(LookPayload(look: Self.computerLook(theme: $0, terminalColors: options.terminalColors))) }
    }

    /// Atelier's themes as its tests write them, wearing `theme`, with the phone's own terminal.
    public static func computerLook(theme: String, terminalColors: TerminalColors) -> ComputerLook {
        // The file is Atelier's own message: it always decodes.
        guard case .look(var look) = try? HostMessage.decode(Data(FakeLook.json.utf8)) else {
            return ComputerLook(theme: "aurora", terminalColors: .theme, terminal: .phone, themes: [.aurora])
        }
        look.theme = theme
        look.terminalColors = terminalColors
        look.terminal = .phone
        return look
    }

    /// What the phone wears with this "Mac"'s look and nothing of its own.
    public static func look(theme: String, terminalColors: TerminalColors) -> EffectiveLook {
        EffectiveLook.resolve(computer: computerLook(theme: theme, terminalColors: terminalColors), phone: PhoneLook())
    }

    static func json(_ object: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    func broadcast(_ json: String) {
        for entry in links { entry.link?.deliver(json) }
    }

    /// The network drops on every channel: each ends as a lost connection does, and the phone connects again by itself.
    func dropLinks() {
        for entry in links { entry.link?.drop() }
    }

    /// The links following a session's conversation.
    func followers(of id: String) -> [FakeHostLink] {
        links.compactMap(\.link).filter { $0.following.contains(id) }
    }

    /// A file committed: the counts in `state` follow, as the computer's do, and the phone is told.
    func recountChanges(without gone: Set<String>) {
        guard options.changes else { return }
        let left = FakeChanges.files.filter { !gone.contains($0.key) }
        for index in sessions.indices { sessions[index].changes = FakeChanges.sessionCounts(sessions[index].id, in: left) }
        for index in projects.indices where projects[index].changes != nil && projects[index].id == FakeChanges.project {
            projects[index].changes = FakeChanges.counts(left)
        }
        broadcastState()
    }

    private func broadcastState() {
        stateVersion += 1
        broadcast(stateJSON)
    }

    private func broadcastLayout(_ project: String) {
        broadcast(Self.encode(LayoutPayload(project: project, layout: layouts[project])))
    }

    func update(_ id: String, _ change: (inout Session) -> Void) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        change(&sessions[index])
        broadcastState()
    }

    /// A link sent its first `state`: the script, if there is one, starts counting, or waits for its signal.
    func stateSent() {
        guard let script = options.script, !scriptStarted else { return }
        scriptStarted = true
        guard let signal = options.scriptSignal else { return play(script) }
        var token: Int32 = 0
        notify_register_dispatch(signal, &token, .main) { [weak self] token in
            notify_cancel(token)
            MainActor.assumeIsolated { self?.play(script) }
        }
    }

    /// The script's changes, the first `scriptDelay` from now.
    private func play(_ script: Options.Script) {
        let delay = options.scriptDelay
        switch script {
        case .states:
            Task { [weak self] in
                try? await Task.sleep(for: delay)
                self?.update("s-tests") { $0.finish() }
                try? await Task.sleep(for: .seconds(2))
                self?.update("s-limits") { $0.askQuestion() }
            }
        case .daylight:
            Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard let self else { return }
                options.theme = "daylight"
                if let look = lookJSON { broadcast(look) }
            }
        }
    }

    // MARK: Device messages

    func receive(_ data: Data, from link: FakeHostLink) {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = message["t"] as? String else { return }
        let id = message["id"] as? String ?? ""
        let rid = message["rid"] as? Int
        // The terminal's own answers to its program (a focus report…) are counted apart from the person's input.
        let answers = type == "input" && TerminalReply.only(message["data"] as? String ?? "")
        log.record(answers ? "answer" : type)
        if Self.schemaProblem(message) != nil {
            var refusal: [String: Any] = ["t": "error", "code": "invalid", "message": Self.notUnderstood]
            refusal["rid"] = rid
            return link.deliver(Self.json(refusal))
        }
        switch type {
        case "attach":
            guard let rid, let cols = message["cols"] as? Int, let rows = message["rows"] as? Int else { return }
            attach(id, rid: rid, size: TerminalSize(cols: cols, rows: rows), fit: message["fit"] as? Bool == true,
                   link: link)
        case "detach":
            link.attached.remove(id)
            link.fitted[id] = nil
        case "input":
            guard link.attached.contains(id), let terminal = terminals[id], let text = message["data"] as? String else {
                link.deliver(Self.json(["t": "error", "code": "invalid", "message": "Not attached."]))
                return
            }
            // Answers go to the program, which takes them in silence: they type nothing and answer no dialog.
            if answers { return }
            // After a fitted attach, the device's input takes the size as Atelier's does: only when it types something.
            if Self.typesSomething(text), let size = link.fitted.removeValue(forKey: id) {
                terminal.size = size
                link.deliver(Self.json(["t": "size", "id": id, "cols": size.cols, "rows": size.rows]))
                link.deliver(Self.json(["t": "out", "id": id, "data": terminal.screen()]))
            }
            let output = terminal.type(text)
            if !output.isEmpty { link.deliver(Self.json(["t": "out", "id": id, "data": output])) }
            if answerTrust(id) { return }
            if terminal.claude, text.contains("\r"), let session = sessions.first(where: { $0.id == id }),
               session.state != .running {
                update(id) { $0.startWorking("Reading the files involved") }
            }
        case "resize":
            guard let terminal = terminals[id], let cols = message["cols"] as? Int, let rows = message["rows"] as? Int
            else { return }
            link.fitted[id] = nil
            terminal.size = TerminalSize(cols: cols, rows: rows)
            // Programs redraw on SIGWINCH.
            if link.attached.contains(id) { link.deliver(Self.json(["t": "out", "id": id, "data": terminal.screen()])) }
        case "create":
            guard let rid else { return }
            if let signal = options.createSignal { return create(data, rid: rid, link: link, on: signal) }
            let lag = options.createLag
            guard lag > .zero else { return create(message, rid: rid, link: link) }
            Task { [weak self] in
                try? await Task.sleep(for: lag)
                self?.create(message, rid: rid, link: link)
            }
        case "answer":
            guard let rid else { return }
            answer(id: id, wait: message["wait"] as? String, choice: message["choice"] as? String, rid: rid, link: link)
        case "rename":
            guard let rid else { return }
            guard sessions.contains(where: { $0.id == id }), let name = message["name"] as? String else {
                return refuse(rid, "not-found", "This session has ended.", link)
            }
            link.deliver(Self.json(["t": "ok", "rid": rid]))
            update(id) { session in
                session.title = name.isEmpty ? (session.claude ? "Claude session" : "zsh") : name
            }
        case "close":
            guard let rid else { return }
            close(id, rid: rid, link: link)
        case "resume":
            guard let rid else { return }
            resume(id, rid: rid, link: link)
        case "dismiss":
            guard let rid else { return }
            guard resumables.contains(where: { $0.id == id }) else {
                return refuse(rid, "not-found", "Nothing to resume.", link)
            }
            resumables.removeAll { $0.id == id }
            link.deliver(Self.json(["t": "ok", "rid": rid]))
            broadcastState()
        case "unpair":
            guard let rid else { return }
            guard options.deviceUnpair else { return refuse(rid, "invalid", Self.notUnderstood, link) }
            unpaired += 1
            pushRegistration = nil
            link.deliver(Self.json(["t": "ok", "rid": rid]))
            link.revoke()
        case "push":
            guard let rid else { return }
            if let token = message["token"] as? String,
               let env = (message["env"] as? String).flatMap(PushEnvironment.init(rawValue:)),
               let key = message["key"] as? String {
                pushRegistration = PushRegistration(token: token, environment: env, key: key)
            } else {
                pushRegistration = nil
            }
            link.deliver(Self.json(["t": "ok", "rid": rid]))
        case "workspace":
            guard let rid else { return }
            newWorkspace(message, rid: rid, link: link)
        case "activity":
            guard let rid else { return }
            newActivity(message, rid: rid, link: link)
        case "renamePlace":
            guard let rid else { return }
            renamePlace(message, rid: rid, link: link)
        case "move":
            guard let rid else { return }
            move(id, to: message["place"] as? String, rid: rid, link: link)
        case "closePlace":
            guard let rid else { return }
            closePlace(message, rid: rid, link: link)
        case "openWindow", "closeWindow":
            guard let rid else { return }
            guard let project = message["project"] as? String,
                  let index = projects.firstIndex(where: { $0.id == project }) else {
                return refuse(rid, "not-found", "No such project.", link)
            }
            if type == "closeWindow" {
                closeWindow(project, sessions: message["sessions"] as? String)
            }
            // The window opens now: git reads its repositories before the changes can be listed.
            if type == "openWindow", project == FakeChanges.project, let reading = options.changesOpening {
                options.changesOpening = nil
                options.changesClosed = false
                options.changesReading = reading
            }
            projects[index].open = type == "openWindow"
            link.deliver(Self.json(["t": "ok", "rid": rid]))
            broadcastState()
        case "follow", "unfollow", "say", "stop", "escape", "dialog", "choose":
            receiveConversation(type, message, id: id, rid: rid, link: link)
        case "image":
            guard let rid else { return }
            receiveImage(message, id: id, rid: rid, link: link)
        case "paste":
            guard let rid else { return }
            paste(message["image"] as? String, into: id, rid: rid, link: link)
        case "context":
            guard let rid else { return }
            receiveContext(id: id, rid: rid, link: link)
        case "voiceStart", "voiceStop", "voiceMute", "voiceHold", "voiceHush", "voiceChoose", "speech":
            receiveVoice(type, message, id: id, rid: rid, link: link)
        case "changes":
            guard let rid else { return }
            receiveChanges(message, rid: rid, link: link)
        case "diff":
            guard let rid else { return }
            receiveDiff(message, rid: rid, link: link)
        default:
            break
        }
    }

    func refuse(_ rid: Int, _ code: String, _ text: String, _ link: FakeHostLink) {
        link.deliver(Self.json(["t": "error", "rid": rid, "code": code, "message": text]))
    }

    private func attach(_ id: String, rid: Int, size: TerminalSize, fit: Bool, link: FakeHostLink) {
        if fit, !options.conversations { return refuse(rid, "invalid", Self.notUnderstood, link) }
        guard let terminal = terminals[id] else {
            return refuse(rid, "not-found", "This session has ended.", link)
        }
        if fit, terminal.claude {
            // An Atelier window shows the session: it keeps the window's size, the device's waits for its typing.
            terminal.size = Self.macWindow
            link.fitted[id] = size
        } else {
            terminal.size = size
            link.fitted[id] = nil
        }
        link.attached.insert(id)
        link.deliver(Self.json(["t": "snapshot", "id": id, "cols": terminal.size.cols, "rows": terminal.size.rows,
                                "data": terminal.snapshot()]))
        link.deliver(Self.json(["t": "ok", "rid": rid]))
        guard id == "s-dev", options.windowTakesSize else { return }
        Task { [weak self, weak link] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, let link, link.attached.contains(id), let terminal = self.terminals[id] else { return }
            // Someone types in the Mac window: it takes its size back.
            terminal.size = Self.macWindow
            link.deliver(Self.json(["t": "size", "id": id, "cols": Self.macWindow.cols, "rows": Self.macWindow.rows]))
            link.deliver(Self.json(["t": "out", "id": id, "data": terminal.screen()]))
        }
    }

    private func create(_ message: [String: Any], rid: Int, link: FakeHostLink) {
        guard let project = message["project"] as? String, let kind = message["kind"] as? String,
              projects.contains(where: { $0.id == project }) else {
            return refuse(rid, "not-found", "No such project.", link)
        }
        if options.refusesCreates { return refuse(rid, "failed", "The project's folder is missing.", link) }
        nextSession += 1
        let claude = kind == "claude"
        // Only another account than the default one is named on a row.
        let account = claude
            ? (message["account"] as? String).flatMap { id in accounts.first { $0.id == id && !$0.isDefault }?.id }
            : nil
        // notes is a folder Claude Code hasn't seen: it asks to trust it before it starts.
        let trusts = claude && project == "p-notes" && options.conversations
        let session = Session(
            id: "s-new-\(nextSession)", project: project, title: claude ? "New session" : "zsh", claude: claude,
            state: .idle, createdAt: Date().timeIntervalSince1970 * 1000, section: .idle,
            color: FakeWorld.colors[nextSession % FakeWorld.colors.count], starting: trusts,
            detail: trusts ? "Starting…" : nil, account: account)
        terminals[session.id] = FakeTerminal(session: session, projectName: projectName(project),
                                               fullScreen: options.fullScreenClaude)
        if claude {
            // No transcript until its first prompt.
            chats[session.id] = FakeChat(key: "c-\(session.id)", entries: [], pending: true,
                                         dialog: trusts ? FakeConversation.trust : nil,
                                         readTarget: FakeConversation.readTarget(project: project))
        }
        let place = message["place"] as? String
        let lag = options.createdStateLag
        guard lag > .zero else {
            publish(session, place: place)
            link.deliver(Self.json(["t": "created", "rid": rid, "id": session.id]))
            broadcastState()
            return
        }
        link.deliver(Self.json(["t": "created", "rid": rid, "id": session.id]))
        Task { [weak self] in
            try? await Task.sleep(for: lag)
            self?.publish(session, place: place)
            self?.broadcastState()
        }
    }

    /// A create held until `signal` is posted. The request travels as it came (`data`, decoded again then): the
    /// notification's handler runs outside the host's actor.
    private func create(_ data: Data, rid: Int, link: FakeHostLink, on signal: String) {
        var token: Int32 = 0
        notify_register_dispatch(signal, &token, .main) { [weak self, weak link] token in
            notify_cancel(token)
            MainActor.assumeIsolated {
                guard let self, let link,
                      let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                self.create(message, rid: rid, link: link)
            }
        }
        notify_post("\(signal).held")
    }

    /// A new session joins the computer's sessions, its project's window open and, if it was asked for, its place.
    private func publish(_ session: Session, place: String?) {
        sessions.append(session)
        if let index = projects.firstIndex(where: { $0.id == session.project }) { projects[index].open = true }
        if let place { join(session.id, place: place, project: session.project) }
    }

    /// A row joins a place of its project's layout, if that place exists.
    private func join(_ id: String, place: String, project: String) {
        guard var layout = layouts[project], var workspaces = layout.workspaces,
              workspaces.places.contains(where: { $0.id == place }) else { return }
        workspaces.members[id] = place
        layout.workspaces = workspaces
        layouts[project] = layout
        broadcastLayout(project)
    }

    private func close(_ id: String, rid: Int, link: FakeHostLink) {
        guard sessions.contains(where: { $0.id == id }) else {
            return refuse(rid, "not-found", "This session has ended.", link)
        }
        sessions.removeAll { $0.id == id }
        terminals[id] = nil
        forgetChat(id)
        link.deliver(Self.json(["t": "ok", "rid": rid]))
        for entry in links where entry.link?.attached.contains(id) == true {
            entry.link?.deliver(Self.json(["t": "exit", "id": id]))
        }
        broadcastState()
    }

    private func answer(id: String, wait: String?, choice: String?, rid: Int, link: FakeHostLink) {
        guard let session = sessions.first(where: { $0.id == id }) else {
            return refuse(rid, "not-found", "This session has ended.", link)
        }
        let current = currentWaits[id] ?? session.wait
        guard session.state == .waiting, session.waitingFor == .permission, let wait, wait == current,
              let choice = choice.flatMap(PermissionChoice.init(rawValue:)) else {
            refuse(rid, "busy", "The request changed", link)
            // The list catches up with the Mac: the request that is really pending shows.
            if let current, current != session.wait {
                currentWaits[id] = nil
                update(id) { $0.wait = current }
            }
            return
        }
        if choice == .allow, noPlainYes.contains(id) {
            return refuse(rid, "invalid", "Open the session to answer", link)
        }
        link.deliver(Self.json(["t": "ok", "rid": rid]))
        if options.conversations, let chat = chats[id] {
            if let dialog = chat.dialog, case .permission(let work) = dialog.purpose {
                // The row answers the dialog its conversation shows, as its Yes or its No would.
                if let ask = session.ask, let page = dialog.page { chat.answered.insert("\(ask).\(page)") }
                return choice == .allow ? allowed(id, work) : rejected(id, entry: work.entry, feedback: nil)
            }
            // A dialog the conversation can't show: Deny still rejects the call it was about.
            if choice == .deny, let call = chat.entries.last(where: \.isUnfinished) {
                return rejected(id, entry: call.n, feedback: nil)
            }
        }
        let what = session.permission ?? "Working"
        update(id) { session in
            switch choice {
            case .allow: session.startWorking(what)
            case .deny: session.becomeIdle()
            }
        }
    }

    private func resume(_ id: String, rid: Int, link: FakeHostLink) {
        guard let resumable = resumables.first(where: { $0.id == id }) else {
            return refuse(rid, "not-found", "Nothing to resume.", link)
        }
        resumables.removeAll { $0.id == id }
        nextSession += 1
        let session = Session(
            id: "s-new-\(nextSession)", project: resumable.project, title: resumable.title, claude: true,
            state: .idle, createdAt: Date().timeIntervalSince1970 * 1000, section: .idle, color: resumable.color,
            starting: true, detail: "Starting…", account: resumable.account)
        sessions.append(session)
        terminals[session.id] = FakeTerminal(session: session, projectName: projectName(resumable.project),
                                               fullScreen: options.fullScreenClaude)
        chats[session.id] = FakeChat(
            key: "c-\(session.id)",
            entries: FakeConversation.resumed(title: resumable.title, now: Date().timeIntervalSince1970 * 1000),
            readTarget: FakeConversation.readTarget(project: resumable.project))
        // As on the Mac, a closed window opens for it.
        if let index = projects.firstIndex(where: { $0.id == resumable.project }) { projects[index].open = true }
        // The resumed session stays where its resumable was.
        if let place = layouts[resumable.project]?.workspaces?.members[id] {
            join(session.id, place: place, project: resumable.project)
        }
        link.deliver(Self.json(["t": "created", "rid": rid, "id": session.id]))
        broadcastState()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            self?.update(session.id) { session in
                session.starting = false
                session.detail = nil
            }
        }
    }

    // MARK: Workspaces and activities

    /// New Workspace, as Atelier's does: only where workspaces are on; with Workspaces in every project, a project
    /// still without them gets them first (as its window does when it opens), the new one comes to the front.
    private func newWorkspace(_ message: [String: Any], rid: Int, link: FakeHostLink) {
        guard let project = message["project"] as? String, projects.contains(where: { $0.id == project }) else {
            return refuse(rid, "not-found", "No such project.", link)
        }
        var layout = layouts[project] ?? Layout()
        let current = layout.workspaces.flatMap { $0.places.contains { $0.parent == nil } ? $0 : nil }
        guard current != nil || options.workspacesEverywhere else {
            return refuse(rid, "invalid", "Workspaces are off in this project. Turn them on in Atelier on this computer.", link)
        }
        var workspaces = current ?? turnOnWorkspaces(project)
        let count = workspaces.places.filter { $0.parent == nil }.count
        guard count < Self.maxWorkspaces else {
            return refuse(rid, "invalid", "This project has \(Self.maxWorkspaces) workspaces already.", link)
        }
        nextPlace += 1
        let id = "w-new-\(nextPlace)"
        let name = Self.placeName(message["name"]) ?? "Workspace \(count + 1)"
        workspaces.places.append(Layout.Place(id: id, name: name, color: NewPlace.workspaceColor(workspaces.places)))
        workspaces.active = id
        layout.workspaces = workspaces
        changed(project, layout, reply: ["t": "created", "rid": rid, "id": id], link: link)
    }

    /// Workspaces on in a project that had none: one, "Workspace 1", holding every row the project has.
    private func turnOnWorkspaces(_ project: String) -> Layout.Workspaces {
        nextPlace += 1
        let id = "w-new-\(nextPlace)"
        let rows = sessions.filter { $0.project == project }.map(\.id)
            + resumables.filter { $0.project == project }.map(\.id)
        return Layout.Workspaces(active: id, activities: options.activities,
                                 places: [Layout.Place(id: id, name: "Workspace 1", color: 1)],
                                 members: Dictionary(rows.map { ($0, id) }, uniquingKeysWith: { first, _ in first }))
    }

    /// New Activity, as Atelier's does: only while activities are on; the new one (folded, in a color of its own) comes
    /// last among its workspace's and to the front, and its workspace opens to show it.
    private func newActivity(_ message: [String: Any], rid: Int, link: FakeHostLink) {
        guard let project = message["project"] as? String, var layout = layouts[project],
              var workspaces = layout.workspaces, let parent = message["workspace"] as? String,
              let index = workspaces.places.firstIndex(where: { $0.id == parent && $0.parent == nil }) else {
            return refuse(rid, "not-found", "No such workspace.", link)
        }
        guard options.activities else {
            return refuse(rid, "invalid", "Activities are off. Turn them on in Atelier on this computer.", link)
        }
        let siblings = workspaces.places.filter { $0.parent == parent }
        guard siblings.count < Self.maxActivities else {
            return refuse(rid, "invalid", "This workspace has \(Self.maxActivities) activities already.", link)
        }
        nextPlace += 1
        let id = "a-new-\(nextPlace)"
        let name = Self.placeName(message["name"]) ?? NewPlace.activityName
        let color = NewPlace.activityColor(in: workspaces.places[index], places: workspaces.places)
        let last = workspaces.places.lastIndex { $0.id == parent || $0.parent == parent } ?? index
        workspaces.places.insert(Layout.Place(id: id, name: name, color: color, parent: parent, open: false),
                                 at: last + 1)
        workspaces.places[index].open = true
        workspaces.active = id
        layout.workspaces = workspaces
        changed(project, layout, reply: ["t": "created", "rid": rid, "id": id], link: link)
    }

    private func renamePlace(_ message: [String: Any], rid: Int, link: FakeHostLink) {
        guard let project = message["project"] as? String, var layout = layouts[project],
              var workspaces = layout.workspaces, let place = message["place"] as? String,
              let index = workspaces.places.firstIndex(where: { $0.id == place }) else {
            return refuse(rid, "not-found", "No such workspace or activity.", link)
        }
        guard let name = Self.placeName(message["name"]),
              name.utf16.count <= DeviceMessage.nameLimit else {
            return refuse(rid, "invalid", "A name needs 1 to \(DeviceMessage.nameLimit) characters.", link)
        }
        workspaces.places[index].name = name
        layout.workspaces = workspaces
        changed(project, layout, reply: ["t": "ok", "rid": rid], link: link)
    }

    /// As dragging the row there in Atelier: it joins the place, and arrives there as a new row.
    private func move(_ id: String, to place: String?, rid: Int, link: FakeHostLink) {
        guard let project = sessions.first(where: { $0.id == id })?.project
                ?? resumables.first(where: { $0.id == id })?.project else {
            return refuse(rid, "not-found", "This session has ended.", link)
        }
        guard var layout = layouts[project], var workspaces = layout.workspaces, let place,
              workspaces.places.contains(where: { $0.id == place }) else {
            return refuse(rid, "not-found", "No such workspace or activity.", link)
        }
        workspaces.members[id] = place
        layout.workspaces = workspaces
        layout.order.sessions.removeAll { $0 == id }
        layout.order.terminals.removeAll { $0 == id }
        changed(project, layout, reply: ["t": "ok", "rid": rid], link: link)
    }

    /// Close Workspace… / Close Activity…, as Atelier's: what is in it moves to the workspace above (below, for the
    /// first) or to the activity's workspace, or stops, its Claude sessions waiting there under Resume.
    private func closePlace(_ message: [String: Any], rid: Int, link: FakeHostLink) {
        guard let project = message["project"] as? String, var layout = layouts[project],
              var workspaces = layout.workspaces, let place = message["place"] as? String,
              workspaces.places.contains(where: { $0.id == place }) else {
            return refuse(rid, "not-found", "No such workspace or activity.", link)
        }
        guard let closing = layout.closing(place) else {
            return refuse(rid, "invalid", "A project's last workspace stays.", link)
        }
        let target = closing.target.id
        let stops = message["sessions"] as? String == "stop"
        // Stopping a workspace takes its activities with it; moving it, they go along to the target as they are.
        let activities = closing.isActivity ? [] : workspaces.places.filter { $0.parent == place }.map(\.id)
        let removed = Set([place] + (stops ? activities : []))
        if stops {
            let inside = Set(workspaces.members.filter { removed.contains($0.value) }.map(\.key))
            stop(sessions.filter { inside.contains($0.id) }.map(\.id), into: target, of: &workspaces)
        } else {
            for index in workspaces.places.indices where workspaces.places[index].parent == place {
                workspaces.places[index].parent = target
            }
        }
        for (id, home) in workspaces.members where removed.contains(home) { workspaces.members[id] = target }
        workspaces.places.removeAll { removed.contains($0.id) }
        if removed.contains(workspaces.active) { workspaces.active = target }
        layout.workspaces = workspaces
        changed(project, layout, reply: ["t": "ok", "rid": rid], link: link)
        // Its stopped rows: gone from the sessions, Claude's under Resume.
        if stops { broadcastState() }
    }

    /// Rows that stop, as closing their place or window stops them: a Claude session waits under Resume (in `place`,
    /// with workspaces), a terminal ends.
    private func stop(_ ids: [String], into place: String?, of workspaces: inout Layout.Workspaces) {
        let now = Date().timeIntervalSince1970 * 1000
        for id in ids {
            guard let session = sessions.first(where: { $0.id == id }) else { continue }
            sessions.removeAll { $0.id == id }
            terminals[id] = nil
            forgetChat(id)
            for entry in links where entry.link?.attached.contains(id) == true {
                entry.link?.deliver(Self.json(["t": "exit", "id": id]))
            }
            if session.claude {
                resumables.insert(Resumable(id: id, project: session.project, title: session.title,
                                            color: session.color, endedAt: now, lastMessageAt: session.lastMessageAt,
                                            account: session.account), at: 0)
                if let place { workspaces.members[id] = place }
            } else {
                workspaces.members[id] = nil
            }
        }
    }

    /// A window closing, as Atelier's setting "ask" has it: told to keep or stop, it does; not told, it keeps what is
    /// busy, and stops the rest when nothing is.
    private func closeWindow(_ project: String, sessions answer: String?) {
        guard projects.first(where: { $0.id == project })?.open == true else { return }
        let mine = sessions.filter { $0.project == project }
        let stops = answer == "stop" || (answer == nil && !mine.contains(where: \.isBusy))
        guard stops else { return }
        var workspaces = layouts[project]?.workspaces ?? Layout.Workspaces(active: "", activities: false, places: [])
        stop(mine.map(\.id), into: nil, of: &workspaces)
        if layouts[project]?.workspaces != nil {
            layouts[project]?.workspaces = workspaces
            broadcastLayout(project)
        }
    }

    /// The change is made in the project's window, opened when it was closed: the answer goes first, the new layout a
    /// moment later.
    private func changed(_ project: String, _ layout: Layout, reply: [String: Any], link: FakeHostLink) {
        layouts[project] = layout
        let index = projects.firstIndex { $0.id == project }
        let opened = index.map { !projects[$0].open } ?? false
        if let index { projects[index].open = true }
        link.deliver(Self.json(reply))
        if opened { broadcastState() }
        let lag = options.layoutLag
        Task { [weak self] in
            try? await Task.sleep(for: lag)
            self?.broadcastLayout(project)
        }
    }

    /// A session that ended: its conversation is followed no more.
    private func forgetChat(_ id: String) {
        chats[id] = nil
        for link in followers(of: id) { link.following.remove(id) }
    }

    /// A name the device sent, trimmed; nil when blank.
    private static func placeName(_ value: Any?) -> String? {
        guard let trimmed = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
        else { return nil }
        return trimmed
    }
}

extension Session {
    /// Working on something, as Atelier shows it.
    mutating func startWorking(_ activity: String) {
        state = .running
        section = .working
        waitingFor = nil
        permission = nil
        wait = nil
        ask = nil
        detail = activity
        unread = false
        lastMessageAt = Date().timeIntervalSince1970 * 1000
    }

    /// Its turn over, not looked at yet: ready for review.
    fileprivate mutating func finish() {
        state = .done
        section = .review
        unread = true
        detail = nil
        agents = nil
        work = nil
        // Its work ended; its wake-ups stay.
        background = background.flatMap { $0.wakes.isEmpty ? nil : BackgroundList(wakes: $0.wakes) }
        lastMessageAt = Date().timeIntervalSince1970 * 1000
    }

    /// Stopped to ask the user a question.
    fileprivate mutating func askQuestion() {
        state = .waiting
        waitingFor = .question
        section = .needs
        detail = "Has a question"
        permission = nil
        wait = nil
        lastMessageAt = Date().timeIntervalSince1970 * 1000
    }

    /// Waiting for nothing: Claude's prompt is free.
    mutating func becomeIdle() {
        state = .idle
        section = .idle
        waitingFor = nil
        permission = nil
        wait = nil
        ask = nil
        detail = nil
        lastMessageAt = Date().timeIntervalSince1970 * 1000
    }

    /// Waiting for a permission or a plan's approval; `wait` only for what a row can answer.
    mutating func startWaiting(ask: String, wait: String? = nil, permission: String? = nil, detail: String) {
        state = .waiting
        section = .needs
        waitingFor = .permission
        self.ask = ask
        self.wait = wait
        self.permission = permission
        self.detail = detail
        lastMessageAt = Date().timeIntervalSince1970 * 1000
    }
}

/// What the fake host received, by message type: a UI test reads it off the app to know, say, that answering from the
/// conversation typed nothing into the terminal. An `input` that is only the terminal's own answers counts as `answer`.
@MainActor
@Observable
public final class FakeHostLog {
    public private(set) var counts: [String: Int] = [:]

    /// "attach N · input N · answer N · resize N · follow N · say N · choose N · unfollow N · image N · paste N ·
    /// changes N · diff N · openWindow N".
    public var summary: String {
        ["attach", "input", "answer", "resize", "follow", "say", "choose", "unfollow", "image", "paste", "changes",
         "diff", "openWindow"]
            .map { "\($0) \(counts[$0] ?? 0)" }
            .joined(separator: " · ")
    }

    func record(_ type: String) {
        counts[type, default: 0] += 1
    }
}

/// A link to the fake host. It reports the same events a relay link would, with a little latency.
@MainActor
public final class FakeHostLink: HostLink {
    public nonisolated let events: AsyncStream<LinkEvent>
    private nonisolated let continuation: AsyncStream<LinkEvent>.Continuation
    private let host: FakeHost
    private let request: HostLinkRequest
    private var finished = false
    private var secured = false
    var attached: Set<String> = []
    /// The sessions whose conversation this link follows.
    var following: Set<String> = []
    /// The device's size for each terminal attached fitted, taken on its first keystroke.
    var fitted: [String: TerminalSize] = [:]
    /// The images the device handed this channel and the computer still holds, by reference.
    var images: [String: FakeImage] = [:]
    /// When each image came and how large it was, for the per-minute limits.
    var imageTimes: [(at: Date, bytes: Int)] = []

    public nonisolated init(request: HostLinkRequest, host: FakeHost) {
        self.request = request
        self.host = host
        (events, continuation) = AsyncStream<LinkEvent>.makeStream()
    }

    public func start() async {
        host.register(self)
        let options = host.options
        Task { [weak self] in
            try? await Task.sleep(for: options.latency)
            guard let self, !self.finished else { return }
            if let code = self.request.pairingCode?.symbols {
                await self.pair(code: code, options: options)
            } else if options.unreachable {
                self.continuation.yield(.hostPresence(online: false))
            } else {
                try? await Task.sleep(for: options.connectDelay)
                guard !self.finished else { return }
                self.continuation.yield(.hostPresence(online: true))
                self.secure()
                self.deliver(FakeHost.json(["t": "welcome", "host": ["name": self.host.name, "platform": "darwin", "app": self.host.options.atelierVersion]]))
                self.sendState()
            }
        }
    }

    /// The first `state`, then each project's layout and the usage, as a real host sends them.
    private func sendState() {
        deliver(host.stateJSON)
        host.stateSent()
        host.layoutsJSON.forEach(deliver)
        if let look = host.lookJSON { deliver(look) }
        if let voice = host.voiceJSON { deliver(voice) }
        let lag = host.options.usageLag
        guard lag > .zero else { return deliver(host.usageJSON) }
        Task { [weak self] in
            try? await Task.sleep(for: lag)
            guard let self else { return }
            self.deliver(self.host.usageJSON)
        }
    }

    private func pair(code: String, options: FakeHost.Options) async {
        if code.hasPrefix("0000") {
            finish(.http(status: 404))
            return
        }
        if code.hasPrefix("PEND") {
            continuation.yield(.hostPresence(online: false))
            return
        }
        continuation.yield(.hostPresence(online: true))
        secure()
        try? await Task.sleep(for: options.approvalDelay)
        guard !finished else { return }
        if code.hasPrefix("DENY") || code.hasPrefix("EXPD") {
            deliver(FakeHost.json(["t": "denied", "reason": code.hasPrefix("DENY") ? "declined" : "expired"]))
            finish(.relay(code: 4410))
            return
        }
        deliver(FakeHost.json(["t": "welcome", "host": ["name": host.name, "platform": "darwin", "app": host.options.atelierVersion], "room": FakeHost.roomId]))
        sendState()
    }

    private func secure() {
        secured = true
        continuation.yield(.secured(host.hello, hostKey: request.channel.pinnedHostKey ?? host.hostKey))
    }

    public func send(_ message: DeviceMessage) async {
        // Nothing reaches a "Mac" that is away.
        guard !finished, secured, !host.away, let data = try? message.encoded() else { return }
        host.receive(data, from: self)
    }

    /// The "Mac" went away (asleep): the relay says it is offline.
    func goAway() {
        guard !finished else { return }
        continuation.yield(.hostPresence(online: false))
    }

    /// The "Mac" is back: online again, then its welcome and state, as after a new handshake.
    func comeBack() {
        guard !finished else { return }
        continuation.yield(.hostPresence(online: true))
        secure()
        deliver(FakeHost.json(["t": "welcome",
                               "host": ["name": host.name, "platform": "darwin", "app": host.options.atelierVersion]]))
        sendState()
    }

    public func close() async {
        finish(.cancelled)
    }

    /// One host message, through the same decoding as a real one. None while the "Mac" is away.
    func deliver(_ json: String) {
        guard !finished, !host.away else { return }
        guard let message = try? HostMessage.decode(Data(json.utf8)) else {
            finish(.protocolError("fake host sent an unreadable message"))
            return
        }
        continuation.yield(.message(message))
    }

    /// The network drops: the link ends as a lost connection does.
    func drop() {
        finish(.network("The network dropped"))
    }

    /// The device is removed: `bye revoked`, then the channel closes as the host asked.
    func revoke() {
        deliver(FakeHost.json(["t": "bye", "reason": "revoked"]))
        finish(.relay(code: 4410))
    }

    private func finish(_ closure: LinkClosure) {
        guard !finished else { return }
        finished = true
        host.linkEnded(self)
        continuation.yield(.closed(closure))
        continuation.finish()
    }
}

/// Fake links, sharing one fake host so sessions created on one connection are there on the next.
public struct FakeHostLinkFactory: HostLinkFactory {
    public let host: FakeHost

    public init(host: FakeHost) {
        self.host = host
    }

    public func makeLink(_ request: HostLinkRequest) -> any HostLink {
        FakeHostLink(request: request, host: host)
    }
}
