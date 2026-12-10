import AtelierCore
import SwiftUI
import UserNotifications
import WidgetKit

@main
struct AtelierApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel?
    @State private var lock: AppLock?
    /// Keeps the widgets' snapshot current; nil without an App Group container.
    @State private var widgets: WidgetFeed?
    /// Keeps the look the app wears in step with the model.
    @State private var looks: LookFeed?
    /// Keeps the Home Screen icon on the theme's; nil when it doesn't follow (the fake host, unless asked).
    @State private var icons: AppIconFeed?
    @State private var router = Router()
    /// "Try without a computer", while it shows: the app on a made-up computer, beside the real one (`DemoSession`).
    @State private var demo: DemoSession?
    /// A link that arrived before the app had started (the tap that launched it); only the latest is kept.
    @State private var earlyLink: URL?
    @State private var launch: LaunchCoordinator
    /// Voice mode on this phone.
    @State private var voice: VoiceController
    /// Keeps voice mode's Live Activity.
    @State private var voiceActivities: VoiceActivityFeed?
    @Environment(\.scenePhase) private var scenePhase
    private let options: LaunchOptions

    init() {
        let options = LaunchOptions.current()
        self.options = options
        // Before the first frame: the launch's timeline is scaled from it.
        Motion.scale = options.motionScale
        AtelierTerminalView.steadyCaret = options.steadyCaret
        ImageClipboard.fixtures = options.fakeClipboardImages
        PhotoPicks.fixtures = options.fakePhotoPicks
        ComposerTextView.exposesPlaceholder = options.exposeMotion
        WhatsNewSeen.buildOverride = options.whatsNewBuild
        if let unfolded = options.accountsUnfolded {
            UserDefaults.standard.set(unfolded, forKey: ControlPanel.accountsOpenKey)
        }
        #if DEBUG
        Pasteboard.fake = options.fakePasteboard
        OpenedLinks.standsIn = options.fakeOpenURL
        // The gallery draws without a model: it wears the fake "Mac"'s theme itself.
        if options.widgetGallery, let theme = options.fakeHostTheme {
            LiveLook.shared.wear(FakeHost.look(theme: theme, terminalColors: .theme))
        }
        #endif
        // Decided once per process, before anything is drawn.
        _launch = State(initialValue: LaunchCoordinator(plays: AppServices.playsLaunch(options),
                                                        placementLag: .milliseconds(options.launchPlacementLag)))
        _voice = State(initialValue: VoiceController(engines: .current(options)))
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if options.isUnitTestHost {
                    // Hosting the unit tests: no UI, no Keychain reads, no connection.
                    Aurora.bg0.ignoresSafeArea()
                } else if options.widgetGallery {
                    // Every widget drawn from fixtures, for the UI tests' screenshots: the app never boots.
                    #if DEBUG
                    WidgetGallery(section: options.widgetGallerySection)
                    #endif
                } else if let demo {
                    // The demo's own model, lock and router; the real app's stay as they were underneath. The bar sits
                    // above the app rather than over it: a navigation bar keeps to the window's safe area, whatever
                    // inset its parent adds.
                    VStack(spacing: 0) {
                        DemoBar(onExit: endDemo)
                        RootView()
                            .environment(demo.model)
                            .environment(demo.lock)
                            .environment(demo.router)
                            .environment(demo.voice)
                            .environment(delegate.notifications)
                            .environment(\.forceSplit, options.forceSplit)
                    }
                    .transition(.opacity)
                } else if let model, let lock {
                    RootView()
                        .environment(model)
                        .environment(lock)
                        .environment(router)
                        .environment(voice)
                        .environment(delegate.notifications)
                        .environment(\.forceSplit, options.forceSplit)
                        .environment(\.appIconFeed, icons)
                        .environment(\.startDemo, StartDemoAction(run: startDemo))
                        .overlay(alignment: .topLeading) { probe }
                        .transition(.opacity)
                } else {
                    Aurora.bg0.ignoresSafeArea()
                        .onAppear {
                            if let url = options.openLinkAtLaunch { receive(url) }
                            // Start a session and Open Needs you (Shortcuts, Siri, controls, the Action button) run
                            // here and hand over a link, followed as a widget's tap: the one that launched the app
                            // waits in the inbox until now.
                            LinkInbox.shared.listen { receive($0.url) }
                            #if DEBUG
                            if let project = options.runStartSessionIntent { runStartSessionIntent(in: project) }
                            #endif
                            boot()
                        }
                }
            }
            // Here, on the view there from the first frame: a link that launches the app arrives while it starts.
            .onOpenURL(perform: receive)
            .overlay { LaunchCover(model: model, lock: lock, router: router) }
            .environment(launch)
            .modifier(MotionEnvironment(options: options))
            .wornScheme()
        }
        .onChange(of: scenePhase) { _, phase in
            if let demo { demo.model.setActive(phase == .active) }
            guard let model, let lock else { return }
            // Every phase, inactive too: the icon is changed only while the app is truly in front.
            icons?.sceneChanged(to: phase)
            switch phase {
            case .active:
                lock.willEnterForeground()
                model.setActive(true)
                delegate.notifications.refresh()
            case .background:
                lock.didEnterBackground()
                model.setActive(false)
                // A link still waiting would otherwise greet the person's return with an old failure.
                router.dropPendingLink()
                // What the person sees next is the Home Screen: its widgets get the latest, dated now.
                widgets?.flush()
            default:
                break
            }
        }
    }

    private func boot() {
        let activities = VoiceActivityFeed(controller: voice, enabled: options.voiceLiveActivity)
        activities.start()
        voiceActivities = activities
        let model = AppServices.makeModel(options)
        // Before anything is drawn from the model: its first frame already wears the computer's look.
        let looks = LookFeed(model: model, reduceMotion: options.reduceMotion)
        looks.start()
        self.looks = looks
        if options.appIconFollows {
            let icons = AppIconFeed(model: model, icons: .main, setter: SystemAppIconSetter())
            icons.start()
            // The scene may already be in front: its phase changed before there was a feed to tell.
            icons.setActive(UIApplication.shared.applicationState == .active)
            self.icons = icons
        }
        // The model's defaults (`AppServices.defaults`): the fake host's are wiped at each launch, so a UI test's toggle
        // never outlives it.
        let lock = AppLock(defaults: model.environment.defaults, suppressed: options.disableAppLock,
                           paired: !model.computers.isEmpty, authenticator: options.authenticator,
                           relockAfter: options.relockAfter)
        self.lock = lock
        router.showsOnboarding = model.computers.isEmpty
        router.linkWait = options.linkWait
        router.lock = lock
        self.model = model
        delegate.notifications.attach(model: model, router: router, enabled: !options.disableNotifications)
        #if DEBUG
        if let action = options.notificationActionAtLaunch { deliverNotificationAction(action, model: model) }
        #endif
        if let store = AppServices.widgetStore(options) {
            let widgets = WidgetFeed(model: model, store: store) {
                WidgetCenter.shared.reloadAllTimelines()
                ControlCenter.shared.reloadAllControls()
            }
            widgets.start()
            self.widgets = widgets
        }
        model.startSelected()
        #if DEBUG
        if let session = options.openChangesAtLaunch { openChanges(of: session, model: model) }
        #endif
        if let earlyLink {
            self.earlyLink = nil
            router.open(earlyLink, model: model)
        }
    }

    /// Enters the demo from the welcome: the real app stays unpaired underneath, untouched.
    private func startDemo() {
        let demo = DemoSession(reduceMotion: options.reduceMotion)
        withAnimation(Aurora.slow) { self.demo = demo }
    }

    /// Leaves the demo: everything it made goes, and the real app wears its own look again.
    private func endDemo() {
        demo?.end()
        withAnimation(Aurora.slow) { demo = nil }
        if let model {
            let looks = LookFeed(model: model, reduceMotion: options.reduceMotion)
            looks.start()
            self.looks = looks
        }
    }

    /// A link from outside: followed right away once the app has started, kept until then.
    private func receive(_ url: URL) {
        // A link from outside (a pairing code the camera read, a widget) is for the real app: the demo gives way.
        if demo != nil { endDemo() }
        if let model {
            router.open(url, model: model)
        } else {
            earlyLink = url
        }
    }

    /// What the fake host received (`-FakeHostProbe YES`), what the stand-in pasteboard holds (`-FakePasteboard YES`)
    /// and the last link opened (`-FakeOpenURL YES`), for a UI test to read (Debug only).
    @ViewBuilder
    private var probe: some View {
        #if DEBUG
        if options.fakeHostProbe, let host = AppServices.fakeHost {
            FakeHostProbe(log: host.log)
        }
        if options.fakePasteboard {
            PasteboardProbe()
        }
        if options.fakeOpenURL {
            OpenedLinkProbe()
        }
        // The alternate icon on the Home Screen, for the icon's UI tests (`-AppIconFollows YES`): one point in the
        // corner, so it never takes a tap.
        if options.useFakeHost, let icons {
            Color.clear
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("App icon")
                .accessibilityValue(icons.shown ?? "primary")
                .accessibilityIdentifier("app-icon")
        }
        #endif
    }

    #if DEBUG
    /// The fake world's waiting permission as a notification the extension opened, acted on as the system hands the
    /// app a response: Allow, Deny, or a tap (`open`).
    private func deliverNotificationAction(_ action: String, model: AppModel) {
        guard let computer = model.selectedComputerID else { return }
        let notice = PushNotice(kind: .waiting, title: "Refactor the sidebar", subtitle: "aurora-web",
                                body: "Needs permission · Bash npm test", project: "p-aurora", id: "s-refactor",
                                at: Date().timeIntervalSince1970 * 1000, wait: "w-refactor-1")
        let info = PushInbox.Opened(computer: computer, notice: notice).routeInfo
        delegate.notifications.respond(info, action: action == "open" ? UNNotificationDefaultActionIdentifier : action)
    }

    /// Opens the Changes sheet of the session `id` (`-OpenChangesAtLaunch`), once the selected computer's state lists
    /// it, as the session's own buttons do; gives up after 30 s.
    private func openChanges(of id: String, model: AppModel) {
        let router = router
        Task {
            let deadline = ContinuousClock.now + .seconds(30)
            while ContinuousClock.now < deadline {
                if let session = model.selectedConnection?.sessions.first(where: { $0.id == id }) {
                    router.sheet = .changes(session)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Runs Start a session in `project` as the system does for Shortcuts or a control: in the app, as it launches.
    private func runStartSessionIntent(in project: String) {
        let intent = StartSessionIntent(project: ProjectEntity(id: project, name: project), kind: .claude, account: nil)
        Task { _ = try? await intent.perform() }
    }
    #endif
}

/// The launch over everything while it plays, told what is beneath: the model and the lock exist from the first
/// frame after boot.
private struct LaunchCover: View {
    let model: AppModel?
    let lock: AppLock?
    let router: Router
    @Environment(LaunchCoordinator.self) private var launch

    var body: some View {
        if launch.phase != .done {
            LaunchOverlay(destination: destination, ready: ready, locked: lock?.isLocked ?? false, router: router)
        }
    }

    /// The lock screen first, else Welcome or the list.
    private var destination: LaunchCoordinator.Destination {
        if lock?.isLocked == true { return .lock }
        return router.showsOnboarding ? .welcome : .list
    }

    /// Welcome and the lock need no wait; the list waits for the selected computer's first state, or for its
    /// connection to stop.
    private var ready: Bool {
        guard let model, let lock else { return false }
        if router.showsOnboarding || lock.isLocked { return true }
        guard let connection = model.selectedConnection else { return true }
        if case .stopped = connection.status { return true }
        return connection.hasState
    }
}

/// Sets the motion environment at the root, from a view so the system's Reduce Motion is tracked live.
private struct MotionEnvironment: ViewModifier {
    let options: LaunchOptions
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    func body(content: Content) -> some View {
        content
            .environment(\.motionReduced, systemReduceMotion || options.reduceMotion)
            .environment(\.exposesMotion, options.exposeMotion)
    }
}

/// Where the app is: onboarding or sessions, the open session and its live terminal, sheets and alerts, and which
/// groups are folded.
@MainActor
@Observable
final class Router {
    enum PairingRoute: Hashable {
        case scanner
        case enterCode
        case pairing
    }

    enum SessionsRoute: Hashable {
        /// The session's own screen: a Claude session's conversation (or its live terminal, in place of it), or a
        /// terminal.
        case session(String)
    }

    enum Sheet: Identifiable {
        /// `presentation` tells this sheet apart from any other New session sheet shown before or after it.
        case newSession(NewSessionTarget, presentation: UUID = UUID())
        case settings
        /// Every account's limits; the account the screen shows is marked.
        case usage(String?)
        /// One Claude account's limits and sessions (its ring in the control center), by id.
        case account(String)
        /// One session's context and its account's limits (the ring beside ··· in its conversation), as it was shown.
        case sessionUsage(Session)
        /// What runs in one session's background, item by item (its background pill), as it was shown.
        case background(Session)
        /// One session's changed files, and each file's lines, as it was shown: always opens on the session's own.
        case changes(Session)
        /// A widget's Allow or Deny: that very request, confirmed with Face ID before it goes.
        case answer(AnswerRequest)
        /// After an update, once: the builds' notes since the one last opened.
        case whatsNew(WhatsNew.Presentation)

        var id: String {
            switch self {
            case .newSession: "new-session"
            case .settings: "settings"
            case .usage: "usage"
            case .account(let id): "account-\(id)"
            case .sessionUsage(let session): "session-usage-\(session.id)"
            case .background(let session): "background-\(session.id)"
            case .changes(let session): "changes-\(session.id)"
            case .answer(let request): "answer-\(request.id)"
            case .whatsNew: "whats-new"
            }
        }
    }

    /// Something that couldn't be done, over everything: what, then why. Each one is told apart from any other, even
    /// one that says the same.
    struct Alert: Equatable {
        let id = UUID()
        var title: String
        var message: String
    }

    /// The screen something that opens a new session started from: the session open then (nil: none) and what
    /// already lay over it. The new session opens only if nothing new has come over that screen by the time it is
    /// created.
    struct Origin {
        var session: String?
        /// The alert up then, by identity.
        var alert: UUID?
        var listCovers = false
        var pairingAnother = false
        var notificationIntro = false
    }

    /// How long a link from outside waits for its computer's connection before saying it couldn't reach it.
    nonisolated static let linkWait: Duration = .seconds(15)

    /// No computer yet (or the last one was unpaired): the onboarding stack is the root.
    var showsOnboarding = true
    var onboardingPath: [PairingRoute] = []
    /// The session on screen: pushed on a phone, beside the list on a wide screen.
    var openSessionID: String? {
        didSet {
            guard openSessionID != oldValue else { return }
            showsTerminal = false
        }
    }
    /// Open Terminal: the open session's screen draws its live terminal in place of its conversation, which keeps
    /// following meanwhile. Another session, or none, takes it away.
    var showsTerminal = false
    /// On a phone, the row a tap entered: its card keeps the selection fill through the push and a moment after
    /// the return. The row clears it once the fill has faded; opening any other session clears it at once.
    var lingering: String?
    /// The lingering row on screen, letting go of its box by itself.
    @ObservationIgnored var lettingGo: String?
    @ObservationIgnored private var lingerRelease: Task<Void, Never>?
    /// The session screens on screen (a session's conversation or terminal, and Open Terminal's live terminal),
    /// each by its own token. None, with no session open, is the list back in full: a phone's pop has
    /// ended. A set, so a screen told twice that it appeared still counts once.
    private(set) var sessionScreensOnScreen: Set<UUID> = []
    var sheet: Sheet?
    /// The sheets up as bottom sheets below full height, each by its own token: the app still shows above them, and
    /// the sessions screen recedes while there is any.
    private(set) var recedingSheets: Set<UUID> = []
    var sheetDepth: Bool { !recedingSheets.isEmpty }

    /// A sheet starts or stops receding the app: with a glide while it is up (opening, or dragged to another
    /// height), at once when it goes.
    func setReceding(_ token: UUID, _ receding: Bool, animated: Bool) {
        guard recedingSheets.contains(token) != receding else { return }
        func apply() {
            if receding { recedingSheets.insert(token) } else { recedingSheets.remove(token) }
        }
        if animated {
            withAnimation(Motion.standard(SheetTiming.recedeDuration)) { apply() }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { apply() }
        }
    }
    /// Pairing another computer, over the sessions.
    var pairingAnother = false
    var pairingAnotherPath: [PairingRoute] = []
    var alert: Alert?
    /// What came of something done from a sheet that has gone (an answer from a widget's link), over the sessions;
    /// it goes by itself.
    var toast: Toast?
    @ObservationIgnored var linkWait = Router.linkWait
    /// The app lock: a link acts only once it is open.
    @ObservationIgnored var lock: AppLock?
    /// The link from outside being followed; a newer one replaces it.
    @ObservationIgnored private var following: Task<Void, Never>?
    /// The New session link whose session is being started on the computer: the request has gone out, so the same
    /// link again (a control tapped twice) starts no second session; it takes the screen over again instead.
    @ObservationIgnored var starting: AtelierLink?
    /// Where `starting` last took the screen over: its session opens only if nothing new has come over it since.
    @ObservationIgnored var startingOrigin: Origin?
    /// The heads' "+" (by identifier) whose session is being started at once (`StartSessionAction`): each spins, and
    /// starts nothing more, until the computer answers.
    var startingPluses: Set<String> = []
    /// The explanation before asking for notification permission, after the first pairing.
    var notificationIntro = false
    /// A sheet, alert or confirmation the sessions list presents of its own (rename, move, close, place names).
    var listCovers = false
    /// Something lies over the sessions and their terminals: a sheet, an alert or confirmation, pairing another
    /// computer, the notifications' explanation, or the lock. State cues wait for it to go.
    var coversSessions: Bool {
        sheet != nil || alert != nil || listCovers || pairingAnother || notificationIntro || lock?.isLocked == true
    }
    /// Groups the person folded or opened on this device, by computer, project and place; the others start as the
    /// layout says.
    var folds: [String: Bool] = [:]

    /// The phone's stack: the list, then the open session.
    var sessionsPath: [SessionsRoute] {
        get { openSessionID.map { [.session($0)] } ?? [] }
        set {
            if case .session(let id)? = newValue.last { openSessionID = id } else { openSessionID = nil }
        }
    }

    /// A link opened from outside: a widget's, a control's or a shortcut's (`AtelierLink`), or an `atelier://pair`
    /// one (the camera app, `simctl openurl`).
    func open(_ url: URL, model: AppModel) {
        if let link = AtelierLink.parse(url) {
            // Its session is being started already: no second one starts. The link takes the screen over again as
            // the first did, and that session opens where it leaves it, if the person stays there.
            if link == starting {
                takeOverAgain()
                return
            }
            // The newest link wins.
            dropPendingLink()
            following = Task { await handle(link, model: model) }
            return
        }
        dropPendingLink()
        do {
            let invite = try PairingInvite.parse(url, policy: model.environment.relayPolicy)
            model.beginPairing(PairingRequest(invite: invite))
            sheet = nil
            if showsOnboarding {
                onboardingPath = [.pairing]
            } else {
                pairingAnotherPath = [.pairing]
                pairingAnother = true
            }
        } catch {
            alert = Alert(title: "Can't pair", message: error.message)
        }
    }

    /// Allow or Deny on a notification (`PushInbox.answerLink`): followed as a widget's answer link, the newest link
    /// winning, except that the notification's session opens under the confirmation.
    func followNotificationAnswer(_ link: AtelierLink, model: AppModel) {
        dropPendingLink()
        following = Task { await handle(link, model: model, showingSession: true) }
    }

    /// A link still waiting for its computer is dropped: neither followed nor said to have failed later.
    func dropPendingLink() {
        following?.cancel()
        following = nil
    }

    /// A session's screen: its conversation for a Claude session, else its terminal.
    func openSession(_ id: String) {
        // Another session opens (a row, a notification, a new session): no card keeps an old session's fill.
        if lingering != id { lingering = nil }
        openSessionID = id
    }

    /// Whether the New session sheet `presentation` is the sheet up.
    func showsNewSession(_ presentation: UUID) -> Bool {
        if case .newSession(_, let shown)? = sheet { shown == presentation } else { false }
    }

    /// A session started from the New session sheet `presentation`, which came up while the session `over` was open
    /// (nil: none), has been created: whether the person is still where they started it, so its terminal may open.
    /// They are while that sheet is still up, or once they let it go and stayed on the list; not once another sheet,
    /// an alert, the lock or another session's terminal has come over it.
    func stayedForNewSession(from presentation: UUID, over: String?) -> Bool {
        let sheetStayed = sheet == nil || showsNewSession(presentation)
        // Nothing else can be over the list while the sheet comes up: only its session counts.
        return sheetStayed && nothingNew(over: Origin(session: over))
    }

    /// A session a link started (a widget's, a control's or a shortcut's) has been created; the link took the screen
    /// over at `origin`. Whether the person is still there, so its terminal may open: not once a sheet, an alert, the
    /// lock or another session's terminal has come over it since. What counts is the screen now: back there from
    /// elsewhere is still there.
    func stayedForLinkSession(from origin: Origin) -> Bool {
        sheet == nil && nothingNew(over: origin)
    }

    /// The screen as it is now, where a link taking it over starts from.
    var currentOrigin: Origin {
        Origin(session: openSessionID, alert: alert?.id, listCovers: listCovers, pairingAnother: pairingAnother,
               notificationIntro: notificationIntro)
    }

    /// Whether nothing new has come over the screen `origin` describes, its sheets aside (each caller judges its own):
    /// no other session's terminal, no alert, list sheet, pairing or notifications' explanation that wasn't there
    /// already, and never the lock.
    private func nothingNew(over origin: Origin) -> Bool {
        let sessionStayed = openSessionID == nil || openSessionID == origin.session
        let alertStayed = alert == nil || alert?.id == origin.alert
        return sessionStayed && alertStayed && (!listCovers || origin.listCovers)
            && (!pairingAnother || origin.pairingAnother) && (!notificationIntro || origin.notificationIntro)
            && lock?.isLocked != true
    }

    /// The computer has created the session the New session sheet `presentation` started (it came up while `over`
    /// was open). That sheet goes whenever it is still the one up, the session may open or not: left there, its Start
    /// would be ready again for a second session. Returns whether the session may take the screen.
    func newSessionCreated(from presentation: UUID, over: String?) -> Bool {
        let stayed = stayedForNewSession(from: presentation, over: over)
        if showsNewSession(presentation) { sheet = nil }
        return stayed
    }

    /// Open Terminal, from the conversation on screen: its session shows the live terminal in its place.
    func openLiveTerminal() {
        guard openSessionID != nil else { return }
        showsTerminal = true
    }

    /// Back from one of a session's screens, the live terminal included: beside the list, the session closes; in the
    /// phone's stack, the screen goes.
    func leave(_ sessionID: String, split: Bool, dismiss: DismissAction) {
        if split {
            openSessionID = nil
        } else {
            dismiss()
        }
    }

    /// The live terminal shows the session's conversation again.
    func backToConversation() {
        showsTerminal = false
    }

    /// Shows `toast` over the sessions for a moment, as the list shows its own.
    func announce(_ toast: Toast) {
        self.toast = toast
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            if self.toast?.id == toast.id { self.toast = nil }
        }
    }

    /// The list is on screen again after a session, nothing in front of it.
    var listIsBack: Bool { openSessionID == nil && sessionScreensOnScreen.isEmpty }

    /// The list is back: the row the person came from lets go of its box once `delay` (its hold and fade) is over.
    /// On screen it does so itself; otherwise (the list moved it away meanwhile, a session that finished under its
    /// terminal) the router lets it go then, so it doesn't light up whenever it comes back.
    func listCameBack(after delay: Duration) {
        lingerRelease?.cancel()
        guard let id = lingering else { return }
        lingerRelease = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, listIsBack, lingering == id, lettingGo != id else { return }
            lingering = nil
        }
    }

    func sessionScreenAppeared(_ screen: UUID) { sessionScreensOnScreen.insert(screen) }

    func sessionScreenDisappeared(_ screen: UUID) { sessionScreensOnScreen.remove(screen) }

    func pairingFinished(model: AppModel, firstComputer: Bool, askNotifications: Bool) {
        model.endPairing()
        withAnimation(Aurora.slow) {
            showsOnboarding = false
            pairingAnother = false
        }
        onboardingPath = []
        pairingAnotherPath = []
        openSessionID = nil
        if firstComputer, askNotifications {
            Task {
                // After the pairing screen has gone.
                try? await Task.sleep(for: .milliseconds(700))
                notificationIntro = true
            }
        }
    }
}

extension PairingInvite.ParseError {
    var message: String {
        switch self {
        case .notAPairingLink: "That isn't an Atelier pairing code."
        case .unsupportedVersion: "This pairing code needs a newer version of the app."
        case .ambiguous, .invalidCode, .invalidHostKey: "That pairing code is damaged. Show a fresh one on your computer."
        case .invalidRelay(.insecure): "This pairing code uses a relay without encryption (http), which this build doesn't allow."
        case .invalidRelay: "This pairing code names a relay that isn't valid."
        }
    }
}
