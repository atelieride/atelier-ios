import AtelierCore
import SwiftUI

/// The sessions and their screens. Compact width: a stack, the list then a session (its conversation, which Open
/// Terminal swaps for the live terminal, or its terminal). Regular width (an unfolded iPhone Duo, an iPad): the list
/// and the session side by side. Where the window's safe area holds the system's status column on the trailing side (a
/// folded iPhone Duo), toolbar actions become that column's vertical rail.
struct SessionsStack: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.forceSplit) private var forceSplit
    @Environment(\.motionReduced) private var reduced
    @State private var spark = SparkCoordinator()
    @State private var cues = StateCues()
    /// The list and the terminal side by side, as last laid out: a new session's arrival asks.
    @State private var sideBySide = false

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let width = proxy.size.width + insets.leading + insets.trailing
            let split = width >= 700 && (sizeClass == .regular || forceSplit)
            Group {
                if split {
                    SplitSessions()
                } else {
                    StackedSessions()
                }
            }
            .environment(\.actionRail, insets.trailing - insets.leading >= 40)
            .environment(\.railWidth, insets.trailing - insets.leading >= 40 ? insets.trailing : 0)
            .environment(\.isSplit, split)
            .onChange(of: split, initial: true) { _, split in sideBySide = split }
        }
        .recedesBehindSheets()
        // A new session's dot, over the list and the toolbar alike.
        .overlay { SparkLayer(spark: spark) }
        .environment(spark)
        // What a head's "+" menu and context menu start at once.
        .environment(\.startSession, StartSessionAction { target, account in start(target, account: account) })
        .background { StateCuesFeed(cues: cues, connection: model.selectedConnection) }
        .environment(cues)
        .onChange(of: router.openSessionID) { _, id in
            guard let id else { return }
            // A terminal opened while a new session arrives: another session's (a tap, a notification), or the new
            // one's own row tapped while its dot flies. Going back or closing a terminal is no reason to stop it.
            spark.terminalOpened(id)
            remember(id)
        }
        .sheet(item: Binding(get: { router.sheet }, set: { router.sheet = $0 })) { sheet in
            Group {
                switch sheet {
                case .newSession(let target, let presentation):
                    if let connection = model.selectedConnection {
                        // The session open as the sheet came up: nothing opens another while the sheet is up without
                        // taking it down.
                        let over = router.openSessionID
                        NewSessionSheet(connection: connection, target: target,
                                        memory: model.recentPlaces.places(for: connection.id)) { id, place in
                            // Where it started is where the person was last, whatever comes of the sheet.
                            remember(place, on: connection.id)
                            created(id, on: connection, from: target.origin, sheet: presentation, over: over)
                        }
                    }
                case .settings:
                    SettingsView()
                case .usage(let current):
                    if let connection = model.selectedConnection {
                        AccountsUsageSheet(accounts: connection.accounts, current: current)
                    }
                case .account(let id):
                    if let connection = model.selectedConnection {
                        AccountSheet(connection: connection, accountID: id) { session in
                            router.sheet = nil
                            Task {
                                // Let the sheet go before showing the session.
                                try? await Task.sleep(for: .milliseconds(350))
                                router.openSession(session)
                            }
                        }
                    }
                case .sessionUsage(let session):
                    if let connection = model.selectedConnection {
                        SessionUsageSheet(connection: connection, shown: session)
                    }
                case .background(let session):
                    if let connection = model.selectedConnection {
                        BackgroundSheet(connection: connection, shown: session)
                    }
                case .changes(let session):
                    if let connection = model.selectedConnection {
                        ChangesSheet(connection: connection, shown: session)
                    }
                case .whatsNew(let presentation):
                    WhatsNewSheet(presentation: presentation)
                case .answer(let request):
                    if let connection = model.connections[request.computer] {
                        AnswerSheet(request: request, connection: connection) {
                            router.sheet = nil
                            Task {
                                // Let the sheet go before showing the session.
                                try? await Task.sleep(for: .milliseconds(350))
                                router.openSession(request.session)
                            }
                        }
                    } else {
                        // Its computer was unpaired meanwhile: nothing left to answer, so the sheet goes rather than
                        // staying up empty.
                        Aurora.bg1
                            .ignoresSafeArea()
                            .onAppear {
                                if case .answer(let shown)? = router.sheet, shown == request { router.sheet = nil }
                            }
                    }
                }
            }
            .wornScheme()
        }
        // Over the list and the terminal alike: what came of an answer the sheet sent as it went.
        .overlay(alignment: .bottom) {
            if let toast = router.toast {
                ToastView(toast: toast)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(toast.id)
            }
        }
        .animation(Aurora.slow, value: router.toast)
        .sensoryFeedback(.success, trigger: router.toast) { _, new in new != nil }
        // Its sheets and the list's know whether they come up as bottom sheets or as form sheets over a wide screen.
        .environment(\.sheetPresenterWidth, sizeClass)
    }

    /// The computer has created the session the New session sheet `presentation` started, however long it took. Its
    /// sheet goes if it is still the one up. Only if the person stayed where they started it (that sheet, or the list
    /// with nothing new over it, on the same computer) does the session arrive; otherwise its row simply shows in the
    /// list: no other sheet is dismissed, and nothing is pushed or opened over where the person went.
    private func created(_ id: String, on connection: ComputerConnection, from plus: String?, sheet presentation: UUID,
                         over: String?) {
        let stayed = router.newSessionCreated(from: presentation, over: over)
        guard stayed, model.selectedConnection === connection else { return }
        arrive(id, from: plus)
    }

    /// A session or terminal a head started at once (`StartSessionAction`): the head's "+" busy (a second start from it
    /// does nothing) until the computer answers; then its place remembered and the arrival the sheet's Start gets, if
    /// the person stayed: nothing new over the screen they tapped on, and the same computer shown. A refusal is a
    /// toast, and leaves the memory as it was. A Claude session whose account the place chooses waits, the "+" busy,
    /// for the computer's accounts if they haven't come yet, as a link's does and for as long at most.
    private func start(_ target: NewSessionTarget, account: Account?) {
        guard let connection = model.selectedConnection, let project = target.project else { return }
        if let plus = target.plus, router.startingPluses.contains(plus) { return }
        let asked = PlaceRef(project: project, place: target.place)
        // A window with workspaces: its workspace in front at the tap, as the sheet chooses.
        let place = NewSessionContext(connection).resolved(asked) ?? asked
        let origin = router.currentOrigin
        if let plus = target.plus { router.startingPluses.insert(plus) }
        Task {
            defer { if let plus = target.plus { router.startingPluses.remove(plus) } }
            // The accounts come with `usage`, after the state: without them the place's account can't be told, and
            // the session would start on the default one.
            if target.kind == .claude, account == nil, connection.accounts.isEmpty {
                _ = await router.waitForAccounts(on: connection, until: ContinuousClock.now + router.linkWait)
                // Another computer shown meanwhile: nothing goes.
                guard model.selectedConnection === connection else { return }
            }
            // The default account is what Atelier uses anyway: only another one is named.
            let chosen = target.kind == .claude
                ? account ?? NewSessionContext(connection).suggestedAccount(for: place)?.account : nil
            let named = chosen.flatMap { $0.isDefault ? nil : $0.id }
            do {
                let id = try await connection.create(project: project, kind: target.kind, place: place.place,
                                                     account: named)
                remember(place, on: connection.id)
                guard router.stayedForLinkSession(from: origin), model.selectedConnection === connection else { return }
                arrive(id, from: target.origin)
            } catch {
                router.announce(Toast(symbol: "exclamationmark.triangle.fill", tint: Aurora.textError,
                                      text: Self.startFailure(error, computer: connection.computer.name)))
            }
        }
    }

    /// What a refused start says: the computer's own words, else that it couldn't be reached.
    static func startFailure(_ error: any Error, computer: String) -> String {
        switch error {
        case RequestError.host(_, let message) where !message.isEmpty: message
        case RequestError.host: "The computer couldn't start it."
        default: "Couldn't reach \(computer)."
        }
    }

    /// A session opened on the phone: its place is where the person was last.
    private func remember(_ session: String) {
        guard let connection = model.selectedConnection,
              let home = NewSessionContext(connection).home(ofSession: session) else { return }
        remember(home, on: connection.id)
    }

    /// `place` becomes the most recent in `computer`'s memory. When it already is (another session of the same place),
    /// nothing is written: switching between neighbouring sessions, the common case, writes no defaults while the
    /// selection glides (a write there was enough to make a tap during the glide come late).
    private func remember(_ place: PlaceRef, on computer: UUID) {
        guard model.recentPlaces.places(for: computer).first != place else { return }
        model.recentPlaces.record(place, for: computer)
    }

    /// A session just created from the sheet opened by the "+" `plus`, or started at once from it: its spark, then
    /// its terminal. On a phone a row the spark landed on is entered as a tap enters it: lit through the push, letting
    /// go on the way back.
    private func arrive(_ id: String, from plus: String?) {
        spark.arrive(id, from: plus, reduced: reduced) {
            // The list in sight: always beside the terminal; on a phone, with no terminal over it.
            sideBySide || router.listIsBack
        } open: { sparked in
            if sparked, !sideBySide { router.lingering = id }
            router.openSession(id)
        }
    }
}

private struct StackedSessions: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.sessionsPath) {
            Group {
                if let connection = model.selectedConnection {
                    SessionsView(connection: connection)
                } else {
                    Aurora.bg0.ignoresSafeArea()
                }
            }
            .navigationDestination(for: Router.SessionsRoute.self) { route in
                if let connection = model.selectedConnection {
                    switch route {
                    case .session(let id):
                        // Another session opened in place is a new screen: its own stream, the old one closed.
                        SessionScreen(connection: connection, sessionID: id).id(id)
                    }
                }
            }
        }
    }
}

/// The list beside the open session; Open Terminal swaps the session's conversation for the live terminal in the
/// column.
private struct SplitSessions: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(SparkCoordinator.self) private var spark
    /// Whether the column holds a terminal, as of the last change. Unknown (nil) until the column has appeared, so a
    /// split that appears with a session already open (a rotation, an unfold) shows it without a spring: only a
    /// terminal replacing the placeholder springs in.
    @State private var holdsTerminal: Bool?
    /// The terminal has just gone back to the placeholder, which dissolves in.
    @State private var dissolving = false
    /// The terminal is springing in: the probe sits on the column, which holds still while the terminal moves.
    @State private var springing = false
    @State private var dissolveSignpost: MotionInterval?
    @State private var dissolveTask: Task<Void, Never>?
    /// Where the placeholder's message sits in the window: a new session's circle opens over a copy of it.
    @State private var placeholderFrame: CGRect?
    /// The new session whose column opens in a circle, as decided when its terminal came (`holdsTerminal` moves on).
    @State private var circling: String?
    /// The new session whose column has opened in a circle.
    @State private var opened: String?

    var body: some View {
        HStack(spacing: 0) {
            NavigationStack {
                if let connection = model.selectedConnection {
                    SessionsView(connection: connection)
                }
            }
            .frame(width: 390)
            Rectangle().fill(Aurora.line).frame(width: 1).ignoresSafeArea()
            NavigationStack {
                column
                    // Only the placeholder and the terminal trade places through this: a switch between sessions
                    // keeps the value, so it keeps the terminal's own rise.
                    .animation(Motion.standard(SplitTiming.dissolve), value: router.openSessionID == nil)
                    .motionProbe("dissolve", active: dissolving)
                    .motionProbe("elastic", active: springing)
                    .onAppear { holdsTerminal = router.openSessionID != nil }
                    .onChange(of: router.openSessionID) { _, id in
                        if let id, opensInCircle(id) { circling = id }
                        holdsTerminal = id != nil
                        if id == nil { dissolve() }
                    }
            }
            // Over the column's navigation bar too, which lies above anything inside the stack.
            .overlay { circle.ignoresSafeArea() }
        }
        .background(Aurora.bg0.ignoresSafeArea())
    }

    /// A new session's terminal opening in a circle: what the column showed before covers it, the bar included, but
    /// for the circle.
    @ViewBuilder private var circle: some View {
        if let opening = spark.opening, opening.session == router.openSessionID, opened != opening.session,
           circling == opening.session || opensInCircle(opening.session) {
            ColumnOpening(y: opening.y, hold: opening.sparked, overPlaceholder: holdsTerminal == false,
                          placeholder: placeholderFrame) {
                opened = opening.session
            }
            .id(opening.session)
            .onAppear { spark.circleOpens() }
        }
    }

    /// A new session's terminal opens in a circle: always after its spark, and without one over the placeholder. Read
    /// as the terminal comes, while `holdsTerminal` still says what the column held.
    private func opensInCircle(_ id: String) -> Bool {
        guard let opening = spark.opening, opening.session == id else { return false }
        return opening.sparked || holdsTerminal == false
    }

    @ViewBuilder private var column: some View {
        if let connection = model.selectedConnection, let id = router.openSessionID {
            SplitTerminal(connection: connection, sessionID: id, entry: entry(for: id), springing: $springing)
                .background(Aurora.bg0.ignoresSafeArea())
                .id(id)
                .transition(.asymmetric(insertion: .identity, removal: .opacity))
        } else {
            SplitPlaceholder()
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { placeholderFrame = $0 }
                .transition(.opacity)
        }
    }

    /// A new session's terminal opens in a circle (after its spark, or over the placeholder); replacing the
    /// placeholder otherwise, a terminal springs in beside the list; between sessions each terminal rises into the
    /// column as one block, at once (nothing is pushed).
    private func entry(for id: String) -> SplitTerminal.Entry {
        if opensInCircle(id) { return .circle }
        return holdsTerminal == false ? .spring : .rise
    }

    private func dissolve() {
        // A dissolve under way ends here, so its probe and signpost don't end early under the new one.
        dissolveTask?.cancel()
        dissolveSignpost?.end()
        dissolving = true
        dissolveSignpost = MotionSignposts.interval(.split)
        dissolveTask = Task {
            try? await Task.sleep(for: .seconds(Motion.seconds(SplitTiming.dissolve)))
            guard !Task.isCancelled else { return }
            dissolving = false
            dissolveSignpost?.end()
            dissolveSignpost = nil
        }
    }
}

struct SplitPlaceholder: View {
    var body: some View {
        ZStack {
            Aurora.bg0.ignoresSafeArea()
            Self.message
        }
        .accessibilityIdentifier("split-placeholder")
    }

    static var message: some View {
        MessageView(symbol: "rectangle.split.2x1", title: "Pick a session",
                    message: "It opens here, beside the list.")
    }
}

// MARK: The list

struct SessionsView: View {
    let connection: ComputerConnection
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.isSplit) private var isSplit
    @Environment(\.motionReduced) private var reduced
    @Environment(SparkCoordinator.self) private var spark: SparkCoordinator?
    @Environment(LaunchCoordinator.self) private var launch: LaunchCoordinator?
    @Environment(\.startSession) private var startSession
    /// Beside the terminal: the row that wears the selection, and the selection on its way to it from a tap.
    @State private var selectionOwner: String?
    @State private var glide = SelectionGlide()
    @State private var answers: [String: AnswerFeedback] = [:]
    @State private var resuming: Set<String> = []
    @State private var renaming: Session?
    @State private var renameText = ""
    @State private var closing: Session?
    @State private var naming: PlaceNaming?
    @State private var moving: MoveRequest?
    @State private var closingWindow: Project?
    @State private var closingPlace: PlaceCloseRequest?
    /// A window opened from here: the list scrolls to it once the computer lists it open.
    @State private var revealing: String?
    @State private var toast: Toast?
    /// The control center's counter whose popup is up.
    @State private var glance: ControlKind?
    /// Where the list ends on screen, in the window: the room a counter's popup has below it.
    @State private var listBottom: CGFloat = 0

    private var online: Bool { connection.status == .online }

    var body: some View {
        ScrollViewReader { proxy in
            list
                .onChange(of: openProjects.map(\.id)) { _, open in
                    guard let id = revealing, open.contains(id) else { return }
                    revealing = nil
                    Task {
                        // Once its rows are laid out.
                        try? await Task.sleep(for: .milliseconds(120))
                        withAnimation(Aurora.slow) { proxy.scrollTo("project-\(id)", anchor: .top) }
                    }
                }
        }
    }

    private var list: some View {
        List {
            Group {
                ComputerHeader(connection: connection)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 6, trailing: 16))
                content
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        // Its visible part, below the bar: where a new session's dot may land.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            spark?.list = frame
            listBottom = frame.maxY
        }
        .overlay { if isSplit { SelectionGlideOverlay(glide: glide) } }
        .onAppear { selectionOwner = router.openSessionID }
        // What the list presents covers the terminal beside it too: the router knows.
        .onChange(of: presenting, initial: true) { _, up in router.listCovers = up }
        .onDisappear { router.listCovers = false }
        // A counter's popup goes when something else takes the screen: a session opened (a link, a notification), a
        // sheet, another computer.
        .onChange(of: router.openSessionID) { glance = nil }
        .onChange(of: router.sheet?.id) { _, sheet in if sheet != nil { glance = nil } }
        .onChange(of: connection.id) { glance = nil }
        // Opened or closed other than by a tap here (a notification, a close): the selection follows at once.
        .onChange(of: router.openSessionID) { _, id in
            guard id != selectionOwner else { return }
            glide.cancel()
            selectionOwner = id
        }
        // Back on the list, a lit row whose session closed meanwhile has nothing left to let go; one that isn't on screen
        // is let go once its time is up.
        .onChange(of: router.listIsBack) { _, back in
            guard back, let id = router.lingering else { return }
            guard connection.sessions.contains(where: { $0.id == id }) else {
                router.lingering = nil
                return
            }
            router.listCameBack(after: .seconds(Motion.seconds(EnterTiming.lingerHold + EnterTiming.lingerFade)))
        }
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .contentMargins(.bottom, 32, for: .scrollContent)
        .refreshable {
            if connection.status != .online { connection.retry() }
            try? await Task.sleep(for: .milliseconds(500))
        }
        .background(Aurora.bg0.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    router.sheet = .settings
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("open-settings")
                .launchRise(step: 0)
            }
            ToolbarItem(placement: .topBarTrailing) {
                // A tap: the New session sheet, already filled. Held: a session or a terminal (the sheet on that
                // kind), a workspace in an open window, then the windows the computer knows but hasn't open.
                Menu {
                    Button("New Session", systemImage: "sparkle") { router.sheet = .newSession(NewSessionTarget()) }
                    Button("New Terminal", systemImage: "terminal") {
                        router.sheet = .newSession(NewSessionTarget(kind: .terminal))
                    }
                    // Only the open windows whose project has workspaces on in Atelier.
                    let open = openProjects.filter { connection.offersWorkspace(in: $0) }
                    if open.count == 1, let project = open.first {
                        Button("New Workspace…", systemImage: "square.on.square") { newWorkspace(in: project) }
                    } else if !open.isEmpty {
                        Menu("New Workspace", systemImage: "square.on.square") {
                            ForEach(open) { project in
                                Button(project.name) { newWorkspace(in: project) }
                            }
                        }
                    }
                    if !closedProjects.isEmpty {
                        Divider()
                        OpenWindowMenu(projects: closedProjects, running: running) { openWindow($0) }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Aurora.onBrand)
                        .frame(width: 32, height: 32)
                        // The brand as a one-color gradient: in the bar the system draws a plain color lighter, a
                        // gradient keeps the computer's exact fill.
                        .background(Circle().fill(LinearGradient(colors: [Aurora.brand, Aurora.brand],
                                                                 startPoint: .top, endPoint: .bottom)))
                        .shadow(color: Aurora.brand.opacity(0.4), radius: 6, y: 2)
                } primaryAction: {
                    router.sheet = .newSession(NewSessionTarget())
                }
                .disabled(!online || connection.projects.isEmpty)
                .accessibilityLabel("New")
                .accessibilityHint("Hold for more choices")
                .accessibilityIdentifier("new-session")
                // A new session's dot sets off here when the "+" that opened the sheet is unknown or gone.
                .sparkOrigin(SparkCoordinator.toolbarPlus)
                .launchRise(step: 0)
            }
        }
        .toolbarBackground(Aurora.bg0, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottom) {
            if let toast {
                ToastView(toast: toast)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(toast.id)
            }
        }
        .animation(Aurora.slow, value: toast)
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
               presenting: renaming) { session in
            TextField("Name", text: $renameText)
                .accessibilityIdentifier("rename-field")
            Button("Rename") { rename(session, to: renameText) }
                .accessibilityIdentifier("rename-confirm")
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Leave it empty to give back the automatic name.")
        }
        .sheet(item: $naming) { naming in
            PlaceNameSheet(naming: naming, layout: connection.layouts[naming.project.id],
                           computer: connection.computer.name) { name in
                try await commit(naming, name: name)
            } failed: { error in
                show(Toast(symbol: "exclamationmark.triangle.fill", tint: Aurora.textError,
                           text: "\(Self.failure(naming)): \(Self.message(error))"))
            }
            .wornScheme()
        }
        .sheet(item: $moving) { request in
            let layout = connection.layouts[request.project.id]
            MoveSheet(request: request, choices: layout?.placeChoices ?? [], current: layout?.home(of: request.id),
                      active: layout?.workspaces?.active) { choice in
                try await move(request, to: choice)
            } failed: { error in
                show(Toast(symbol: "exclamationmark.triangle.fill", tint: Aurora.textError,
                           text: "Couldn't move: \(Self.message(error))"))
            }
            .wornScheme()
        }
        .sensoryFeedback(.success, trigger: answers.values.filter { if case .answered = $0 { true } else { false } }.count)
    }

    /// A place head's swipe: Close (unless it is the project's last workspace), Rename.
    @ViewBuilder
    private func placeSwipe(_ place: AtelierCore.Layout.Place, project: Project,
                            _ request: PlaceCloseRequest?) -> some View {
        if online {
            if let request {
                Button { closingPlace = request } label: { Label("Close", systemImage: "xmark") }
                    .tint(Aurora.error)
                    .accessibilityIdentifier("swipe-close-place-\(place.id)")
            }
            Button { naming = PlaceNaming(project: project, purpose: .rename(place)) } label: {
                Label("Rename", systemImage: "pencil")
            }
            .tint(Aurora.violet)
            .accessibilityIdentifier("swipe-rename-place-\(place.id)")
        }
    }

    // MARK: Windows

    /// Closing a window's question, beside its head.
    private func windowCloseDialog(_ project: Project) -> CloseDialog<Project> {
        let busy = busyRows(project)
        let computer = connection.computer.name
        let message = busy.sessions + busy.terminals > 0
            ? "\(Self.busyText(busy)) in it on \(computer). Keep them running with the window closed, or stop them: Claude sessions can be resumed."
            : "It closes on \(computer), as closing it there does. Open it again from +."
        let choices: [CloseDialog<Project>.Choice] = busy.sessions + busy.terminals > 0
            ? [.init(title: "Keep Them Running", id: "close-window-keep") { closeWindow($0, sessions: .keep) },
               .init(title: "Stop Them", id: "close-window-stop", destructive: true) { closeWindow($0, sessions: .stop) }]
            : [.init(title: "Close Window", id: "close-window-confirm", destructive: true) { closeWindow($0, sessions: nil) }]
        return CloseDialog(title: "Close the “\(project.name)” window?", message: message, choices: choices,
                           item: Binding(get: { closingWindow?.id == project.id ? closingWindow : nil },
                                         set: { if $0 == nil { closingWindow = nil } }))
    }

    /// What closing a project's window would ask about: its Claude sessions working or waiting, its terminals running
    /// a command.
    private func busyRows(_ project: Project) -> (sessions: Int, terminals: Int) {
        let busy = connection.sessions.filter { $0.project == project.id && $0.isBusy }
        return (busy.filter(\.claude).count, busy.filter { !$0.claude }.count)
    }

    static func busyText(_ busy: (sessions: Int, terminals: Int)) -> String {
        let sessions = busy.sessions == 1 ? "1 session" : "\(busy.sessions) sessions"
        let terminals = busy.terminals == 1 ? "1 terminal" : "\(busy.terminals) terminals"
        switch (busy.sessions, busy.terminals) {
        case (0, let n): return "\(terminals) \(n == 1 ? "is" : "are") still running a command"
        case (let n, 0): return "\(sessions) \(n == 1 ? "is" : "are") still working"
        default: return "\(sessions) and \(terminals) are still busy"
        }
    }

    private func closeWindow(_ project: Project, sessions: WindowClosing?) {
        perform("Couldn't close the window") {
            try await connection.closeWindow(project.id, sessions: sessions)
            show(Toast(symbol: "macwindow", tint: Aurora.projectColor(project.color),
                       text: "Closed \(project.name) on \(connection.computer.name)"))
        }
    }

    /// Opens the window on the computer; the list shows it, unfolded, once the computer's state says it is open.
    private func openWindow(_ project: Project) {
        router.folds["\(connection.id.uuidString)/\(project.id)"] = false
        revealing = project.id
        perform("Couldn't open the window") {
            try await connection.openWindow(project.id)
            show(Toast(symbol: "macwindow", tint: Aurora.projectColor(project.color),
                       text: "Opened \(project.name) on \(connection.computer.name)"))
        }
    }

    // MARK: Closing places

    /// Closing a workspace's or an activity's question, beside its head.
    private func placeCloseDialog(_ place: AtelierCore.Layout.Place) -> CloseDialog<PlaceCloseRequest> {
        let request = closingPlace?.id == place.id ? closingPlace : nil
        let choices: [CloseDialog<PlaceCloseRequest>.Choice]
        if let request, request.sessions + request.terminals > 0 {
            choices = [.init(title: "Move Them to \(request.close.target.name)", id: "close-place-move") {
                           closePlace($0, sessions: .move)
                       },
                       .init(title: "Stop Them, Resume Later", id: "close-place-stop", destructive: true) {
                           closePlace($0, sessions: .stop)
                       }]
        } else {
            choices = [.init(title: request?.close.isActivity == true ? "Close Activity" : "Close Workspace",
                             id: "close-place-confirm", destructive: true) { closePlace($0, sessions: .move) }]
        }
        return CloseDialog(title: "Close “\(place.name)”?", message: request.map(Self.placeCloseText) ?? "",
                           choices: choices,
                           item: Binding(get: { request }, set: { if $0 == nil { closingPlace = nil } }))
    }

    /// The question for closing a group's place, or nil for the project's last workspace (it stays).
    private func closeRequest(_ group: SidebarGroup, project: Project) -> PlaceCloseRequest? {
        guard let close = connection.layouts[project.id]?.closing(group.id) else { return nil }
        let rows = ([group] + group.activities).flatMap(\.allSessions)
        return PlaceCloseRequest(project: project, close: close, sessions: rows.filter(\.claude).count,
                                 terminals: rows.filter { !$0.claude }.count,
                                 activities: close.isActivity ? 0 : group.activities.count)
    }

    static func placeCloseText(_ request: PlaceCloseRequest) -> String {
        let sessions = request.sessions == 1 ? "1 session" : "\(request.sessions) sessions"
        let terminals = request.terminals == 1 ? "1 terminal" : "\(request.terminals) terminals"
        let count = request.sessions + request.terminals
        let inside = switch (request.sessions, request.terminals) {
        case (0, 0): "Nothing is running in it."
        case (_, 0): "\(sessions) \(count == 1 ? "is" : "are") in it."
        case (0, _): "\(terminals) \(count == 1 ? "is" : "are") in it."
        default: "\(sessions) and \(terminals) are in it."
        }
        guard request.activities > 0 else { return inside }
        let activities = request.activities == 1 ? "its activity" : "its \(request.activities) activities"
        return "\(inside) Moving them takes \(activities) to \(request.close.target.name) as they are."
    }

    private func closePlace(_ request: PlaceCloseRequest, sessions: PlaceClosing) {
        let project = request.project
        perform("Couldn't close it") {
            try await connection.closePlace(request.close.place.id, in: project.id, sessions: sessions)
            // Where its rows went opens, so they are seen there.
            if sessions == .move, request.sessions + request.terminals > 0 {
                unfold(request.close.target.id, in: project)
            }
            show(Toast(symbol: "xmark.circle.fill", tint: Aurora.projectColor(request.close.place.color),
                       text: "Closed \(request.close.place.name)"))
        }
    }

    /// The list is seen: no terminal over it (on a phone), no sheet, alert or lock, and the launch over.
    private var listInSight: Bool {
        (isSplit || router.listIsBack) && !router.coversSessions && (launch?.phase ?? .done) == .done
    }

    /// One of the list's own sheets, alerts or confirmations is up.
    private var presenting: Bool {
        naming != nil || moving != nil || renaming != nil || closing != nil || closingWindow != nil
            || closingPlace != nil || glance != nil
    }

    /// The projects whose window is open on the computer: the list shows them, as the computer does.
    private var openProjects: [Project] { connection.projects.filter(\.open) }

    /// The windows the computer knows but hasn't open (recent projects, and closed ones still running something):
    /// offered to open.
    private var closedProjects: [Project] { connection.projects.filter { !$0.open } }

    /// What still runs in a project: its sessions and terminals.
    private func running(_ project: Project) -> Int {
        connection.sessions.filter { $0.project == project.id }.count
    }

    /// The control center's counters: the Claude sessions of the windows the list shows.
    private var counts: ControlCounts {
        ControlCounts(sessions: connection.sessions, open: Set(openProjects.map(\.id)))
    }

    @ViewBuilder
    private var content: some View {
        if case .stopped(let problem) = connection.status {
            StoppedCard(connection: connection, problem: problem)
                .listRowRise(step: Self.firstRowStep)
        } else if !connection.hasState {
            LoadingRows()
                .listRowRise(step: Self.firstRowStep)
        } else if connection.projects.isEmpty {
            MessageView(symbol: "folder", title: "No projects yet",
                        message: "Open a project in Atelier on \(connection.computer.name) and it shows up here.")
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
                .listRowRise(step: Self.firstRowStep)
        } else if openProjects.isEmpty {
            // The accounts still matter with every window closed: the panel stays, its counters at zero.
            controlPanel
            NoWindows(computer: connection.computer.name, projects: closedProjects, running: running,
                      online: online) { openWindow($0) }
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
                .listRowRise(step: Self.firstRowStep)
        } else {
            controlPanel
            let items = SidebarItems(connection: connection, folds: router.folds)
            // Once per pass, for every head's "+" (`startAccounts`).
            let context = NewSessionContext(connection)
            ForEach(Array(items.items.enumerated()), id: \.element.id) { index, item in
                let step = Self.firstRowStep + index
                rising(item, step: step, context: context)
                    .listRowInsets(EdgeInsets(top: item.spacing.top, leading: 16 + item.indent,
                                              bottom: item.spacing.bottom, trailing: item.band == nil ? 16 : 20))
                    .listRowBackground(ItemBackground(item: item, step: step))
            }
        }
    }

    private var controlPanel: some View {
        ControlPanel(connection: connection, counts: counts, glance: $glance, answers: answers,
                     listBottom: listBottom) { session, choice in
            answer(session, choice)
        } enter: { id in
            enter(id)
        } openChanges: { session in
            router.sheet = .changes(session)
        } openAccount: { id in
            router.sheet = .account(id)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 6, trailing: 16))
    }

    /// The launch's rise: the toolbar's buttons first (0), the computer and its connection (1), the control center
    /// (2), then the rows in order.
    private static let firstRowStep = 3

    /// A row rising as the launch lands, as one: rows are flat, with no surface of their own to stay put. A Claude
    /// session raises its parts itself, over its permission card should a plate have landed there.
    @ViewBuilder
    private func rising(_ item: SidebarItem, step: Int, context: NewSessionContext) -> some View {
        if case .row(.session(let session, _)) = item.content, session.claude {
            row(item, context: context).launchStep(step)
        } else {
            row(item, context: context).listRowRise(step: step)
        }
    }

    /// `context`: the new session's choices over this pass of the list, which every head's "+" shares.
    @ViewBuilder
    private func row(_ item: SidebarItem, context: NewSessionContext) -> some View {
        switch item.content {
        case .projectHead(let project, let dot, let folded):
            let here = NewSessionTarget(project: project.id)
            ProjectHeadRow(project: project, dot: dot, folded: folded, canCreate: online,
                           canNewWorkspace: connection.offersWorkspace(in: project),
                           accounts: startAccounts(here, in: context)) {
                toggle(item.foldKey, folded: folded)
            } newSession: { plus, account in
                start(here, head: project.id, from: plus, account: account)
            } newTerminal: { plus in
                start(here, .terminal, head: project.id, from: plus)
            } moreOptions: { plus in
                moreOptions(here, from: plus)
            } newWorkspace: {
                newWorkspace(in: project)
            } closeWindow: {
                closingWindow = project
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if online {
                    Button { closingWindow = project } label: { Label("Close", systemImage: "xmark") }
                        .tint(Aurora.error)
                        .accessibilityIdentifier("swipe-close-project-\(project.id)")
                }
            }
            .modifier(windowCloseDialog(project))
        case .workspaceHead(let group, let place, let project, let folded):
            let request = closeRequest(group, project: project)
            let here = NewSessionTarget(project: project.id, place: place.id)
            WorkspaceHeadRow(group: group, place: place, folded: folded, canCreate: online, canClose: request != nil,
                             canNewActivity: connection.offersActivity(in: project),
                             accounts: startAccounts(here, in: context)) {
                toggle(item.foldKey, folded: folded)
            } newSession: { plus, account in
                start(here, head: place.id, from: plus, account: account)
            } newTerminal: { plus in
                start(here, .terminal, head: place.id, from: plus)
            } moreOptions: { plus in
                moreOptions(here, from: plus)
            } newActivity: {
                naming = PlaceNaming(project: project, purpose: .newActivity(workspace: place))
            } rename: {
                naming = PlaceNaming(project: project, purpose: .rename(place))
            } close: {
                if let request { closingPlace = request }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) { placeSwipe(place, project: project, request) }
            .modifier(placeCloseDialog(place))
        case .activityHead(let group, let place, let project, let folded):
            let request = closeRequest(group, project: project)
            let here = NewSessionTarget(project: project.id, place: place.id)
            ActivityHeadRow(group: group, place: place, folded: folded, canCreate: online,
                            accounts: startAccounts(here, in: context)) {
                toggle(item.foldKey, folded: folded)
            } newSession: { plus, account in
                start(here, head: place.id, from: plus, account: account)
            } newTerminal: { plus in
                start(here, .terminal, head: place.id, from: plus)
            } moreOptions: { plus in
                moreOptions(here, from: plus)
            } rename: {
                naming = PlaceNaming(project: project, purpose: .rename(place))
            } close: {
                if let request { closingPlace = request }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) { placeSwipe(place, project: project, request) }
            .modifier(placeCloseDialog(place))
        case .sectionLabel(let kind, let first):
            SectionLabelRow(kind: kind, first: first)
        case .emptyPlace:
            Text("Nothing here yet")
                .font(AuroraFont.ui(13.5, relativeTo: .footnote))
                .foregroundStyle(Aurora.text4)
                .padding(.vertical, 6)
                .padding(.leading, 4)
                .accessibilityIdentifier(item.id)
        case .row(.session(let session, let pinned)):
            sessionRow(session, pinned: pinned)
        case .row(.resumable(let resumable, let pinned)):
            ResumeRowView(resumable: resumable, account: chipAccount(resumable.account), pinned: pinned,
                          busy: resuming.contains(resumable.id)) {
                resume(resumable)
            } dismiss: {
                dismiss(resumable)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { dismiss(resumable) } label: { Label("Dismiss", systemImage: "xmark") }
                    .tint(Aurora.error)
                if let request = moveRequest(resumable) {
                    Button { moving = request } label: { Label("Move", systemImage: "arrow.right.square") }
                        .tint(Aurora.move)
                        .accessibilityIdentifier("swipe-move-\(resumable.id)")
                }
            }
            .contextMenu {
                Button("Resume", systemImage: "arrow.clockwise") { resume(resumable) }
                if let request = moveRequest(resumable) {
                    Button("Move to…", systemImage: "arrow.right.square") { moving = request }
                }
                Button("Dismiss", systemImage: "xmark", role: .destructive) { dismiss(resumable) }
            }
            .accessibilityActions {
                if let request = moveRequest(resumable) { Button("Move") { moving = request } }
            }
        }
    }

    @ViewBuilder
    private func sessionRow(_ session: Session, pinned: Bool) -> some View {
        let current = isSplit && router.openSessionID == session.id
        // While the selection flies to it, the row waits for the pill to land.
        let lit = selectionOwner == session.id && glide.flight == nil
        let split: RowSelection.Fill? = isSplit ? (lit ? .lit : .unlit) : nil
        let tracked = isSplit && !reduced && glide.tracks(session.id, owner: selectionOwner)
        LingeringSelection(id: session.id, split: split) { fill in
            let selection = RowSelection(fill: fill, current: current)
            if session.claude {
                SessionRowView(session: session, account: chipAccount(session.account), pinned: pinned,
                               selection: selection, inSight: listInSight, feedback: answers[session.id]) {
                    enter(session.id)
                } answer: { choice in
                    answer(session, choice)
                }
            } else {
                TerminalRowView(session: session, pinned: pinned, selection: selection) {
                    enter(session.id)
                }
            }
        }
        .sparkArrival(session.id)
        // Where the selection's pill leaves from and lands: the row's frame, read only while it may take part.
        .background {
            if tracked {
                Color.clear
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        glide.report(session.id, frame: frame)
                    }
                    .onDisappear { glide.report(session.id, frame: .null) }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button { closing = session } label: { Label("Close", systemImage: "xmark") }
                .tint(Aurora.error)
                .accessibilityIdentifier("swipe-close-\(session.id)")
            Button {
                renameText = session.title
                renaming = session
            } label: { Label("Rename", systemImage: "pencil") }
                .tint(Aurora.violet)
                .accessibilityIdentifier("swipe-rename-\(session.id)")
            if let request = moveRequest(session) {
                Button { moving = request } label: { Label("Move", systemImage: "arrow.right.square") }
                    .tint(Aurora.move)
                    .accessibilityIdentifier("swipe-move-\(session.id)")
            }
        }
        .contextMenu {
            Button("Open", systemImage: "terminal") { enter(session.id) }
            if session.answerableWait != nil {
                Button("Allow", systemImage: "checkmark") { answer(session, .allow) }
                Button("Deny", systemImage: "hand.raised") { answer(session, .deny) }
            }
            Divider()
            Button("Rename…", systemImage: "pencil") {
                renameText = session.title
                renaming = session
            }
            if let request = moveRequest(session) {
                Button("Move to…", systemImage: "arrow.right.square") { moving = request }
            }
            Button(session.claude ? "Close Session…" : "Close Terminal…", systemImage: "xmark", role: .destructive) {
                closing = session
            }
        }
        .accessibilityActions {
            if session.answerableWait != nil {
                Button("Allow") { answer(session, .allow) }
                Button("Deny") { answer(session, .deny) }
            }
            Button("Rename") {
                renameText = session.title
                renaming = session
            }
            if let request = moveRequest(session) { Button("Move") { moving = request } }
            Button("Close") { closing = session }
        }
        .modifier(sessionCloseDialog(session))
    }

    /// Closing a session's question, beside its row (presented from the list, it would point at the list's middle).
    private func sessionCloseDialog(_ session: Session) -> CloseDialog<Session> {
        let computer = connection.computer.name
        return CloseDialog(title: "Close “\(session.title)”?",
                           message: session.claude ? "It closes on \(computer) as closing its tab there does."
                                                   : "Its shell and what runs in it end on \(computer).",
                           choices: [.init(title: session.claude ? "Close Session" : "Close Terminal",
                                           id: "close-confirm", destructive: true) { close($0) }],
                           item: Binding(get: { closing?.id == session.id ? closing : nil },
                                         set: { if $0 == nil { closing = nil } }))
    }

    /// A row opens its session. On a phone it lights at once (the selection's box) and stays lit through the push;
    /// beside the terminal the selection glides there from the row that had it (crossfades under Reduce Motion).
    private func enter(_ id: String) {
        guard isSplit else {
            router.lingering = id
            router.openSession(id)
            return
        }
        let from = router.openSessionID
        router.openSession(id)
        guard let from, from != id else {
            selectionOwner = id
            return
        }
        guard !reduced else {
            withAnimation(Motion.standard(EnterTiming.crossfade)) { selectionOwner = id }
            return
        }
        glide.fly(from: from, to: id)
        selectionOwner = id
    }

    /// The New session sheet for `target`, from the head's "+" `plus` (a tap; nil: its context menu's More Options…):
    /// where its dot sets off.
    private func moreOptions(_ target: NewSessionTarget, from plus: String?) {
        var target = target
        target.origin = plus
        target.fromHead = true
        router.sheet = .newSession(target)
    }

    /// A `kind` started at once in `target`, from the head of `head` (a project or a place): its "+" `plus`, where the
    /// dot sets off, or its context menu (nil: the dot leaves from the bar's "+"). `account` nil: the one the place
    /// suggests.
    private func start(_ target: NewSessionTarget, _ kind: SessionKind = .claude, head: String, from plus: String?,
                       account: Account? = nil) {
        var target = target
        target.kind = kind
        target.origin = plus
        target.plus = NewSessionTarget.plus(of: head)
        startSession?(target, account: account)
    }

    /// The accounts a head's "+" offers, as `context` (this pass of the list) suggests them: with one account, nothing
    /// to choose or name.
    private func startAccounts(_ target: NewSessionTarget, in context: NewSessionContext) -> StartAccounts {
        let accounts = context.accounts
        guard accounts.count > 1, let project = target.project else { return StartAccounts() }
        let automatic = context.suggestedAccount(for: PlaceRef(project: project, place: target.place))?.account
        return StartAccounts(automatic: automatic, others: accounts.filter { $0.id != automatic?.id })
    }

    // MARK: Workspaces and activities

    private func newWorkspace(in project: Project) {
        naming = PlaceNaming(project: project, purpose: .newWorkspace)
    }

    /// A row of a project with somewhere else to go: two places at least.
    private func moveRequest(_ session: Session) -> MoveRequest? {
        moveRequest(id: session.id, title: session.title, kind: session.claude ? .claude : .terminal,
                    color: session.color, project: session.project)
    }

    private func moveRequest(_ resumable: Resumable) -> MoveRequest? {
        moveRequest(id: resumable.id, title: resumable.title, kind: .resumable, color: resumable.color,
                    project: resumable.project)
    }

    private func moveRequest(id: String, title: String, kind: MoveRequest.Kind, color: String?,
                             project: String) -> MoveRequest? {
        guard online, let project = connection.projects.first(where: { $0.id == project }),
              (connection.layouts[project.id]?.placeChoices.count ?? 0) > 1 else { return nil }
        return MoveRequest(id: id, title: title, kind: kind, color: color, project: project)
    }

    /// What the naming sheet sends. A new place opens on this device (its workspace too, for an activity), so it
    /// shows as soon as the computer's layout has it.
    private func commit(_ naming: PlaceNaming, name: String) async throws {
        let project = naming.project
        switch naming.purpose {
        case .newWorkspace:
            let id = try await connection.createWorkspace(in: project.id, name: name)
            unfold(id, in: project)
        case .newActivity(let workspace):
            let id = try await connection.createActivity(in: project.id, workspace: workspace.id, name: name)
            unfold(workspace.id, in: project)
            unfold(id, in: project)
        case .rename(let place):
            try await connection.renamePlace(place.id, in: project.id, to: name)
        }
    }

    private static func failure(_ naming: PlaceNaming) -> String {
        switch naming.purpose {
        case .newWorkspace: "Couldn't create the workspace"
        case .newActivity: "Couldn't create the activity"
        case .rename: "Couldn't rename"
        }
    }

    /// Moves the row, then opens where it went (and that activity's workspace), so it is seen arriving there.
    private func move(_ request: MoveRequest, to choice: PlaceChoice) async throws {
        try await connection.move(request.id, to: choice.id)
        if let parent = choice.place.parent { unfold(parent, in: request.project) }
        unfold(choice.id, in: request.project)
        show(Toast(symbol: "arrow.right.square.fill", tint: Aurora.projectColor(choice.place.color),
                   text: "Moved to \(choice.place.name)"))
    }

    /// Opens a place's group on this device (folding is the device's own).
    private func unfold(_ place: String, in project: Project) {
        withAnimation(Aurora.medium) {
            router.folds["\(connection.id.uuidString)/\(project.id)/\(place)"] = false
        }
    }

    /// An account worth naming on a row: a known one other than the default.
    private func chipAccount(_ id: String?) -> Account? {
        guard let id, let account = connection.accounts.first(where: { $0.id == id }), !account.isDefault else {
            return nil
        }
        return account
    }

    private func toggle(_ key: String, folded: Bool) {
        withAnimation(Aurora.medium) { router.folds[key] = !folded }
    }

    // MARK: Actions

    private func answer(_ session: Session, _ choice: PermissionChoice) {
        guard answers[session.id]?.isFailure ?? true else { return }
        answers[session.id] = .sending(choice)
        Task {
            do {
                try await connection.answer(session, choice)
                answers[session.id] = .answered(choice)
                show(Toast(symbol: choice == .allow ? "checkmark.circle.fill" : "hand.raised.fill",
                           tint: choice == .allow ? Aurora.done : Aurora.text3,
                           text: choice == .allow ? "Allowed · \(session.title)" : "Denied · \(session.title)"))
                try? await Task.sleep(for: .seconds(2.2))
                if answers[session.id] == .answered(choice) { answers[session.id] = nil }
            } catch {
                answers[session.id] = .failed(Self.answerError(error))
                try? await Task.sleep(for: .seconds(5))
                if case .failed? = answers[session.id] { answers[session.id] = nil }
            }
        }
    }

    static func answerError(_ error: any Error) -> String {
        switch error {
        case RequestError.host(.busy, let message) where message == "The request changed":
            "The request changed. Look at it again before answering."
        case RequestError.host(_, let message) where !message.isEmpty:
            message
        default:
            "Couldn't reach the computer. Try again."
        }
    }

    private func rename(_ session: Session, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != session.title else { return }
        perform("Couldn't rename") { try await connection.rename(session.id, to: trimmed) }
    }

    private func close(_ session: Session) {
        if router.openSessionID == session.id { router.openSessionID = nil }
        perform("Couldn't close") { try await connection.close(session.id) }
    }

    private func resume(_ resumable: Resumable) {
        guard !resuming.contains(resumable.id) else { return }
        resuming.insert(resumable.id)
        Task {
            do {
                let id = try await connection.resume(resumable.id)
                resuming.remove(resumable.id)
                router.openSession(id)
            } catch {
                resuming.remove(resumable.id)
                show(Toast(symbol: "exclamationmark.triangle.fill", tint: Aurora.textError,
                           text: "Couldn't resume: \(Self.message(error))"))
            }
        }
    }

    private func dismiss(_ resumable: Resumable) {
        perform("Couldn't dismiss") { try await connection.dismiss(resumable.id) }
    }

    private func perform(_ failure: String, _ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
            } catch {
                show(Toast(symbol: "exclamationmark.triangle.fill", tint: Aurora.textError,
                           text: "\(failure): \(Self.message(error))"))
            }
        }
    }

    static func message(_ error: any Error) -> String {
        if (error as? RequestError)?.needsNewerHost == true { return "update Atelier on the computer for this." }
        if case RequestError.host(_, let message) = error, !message.isEmpty { return message }
        return "the computer didn't answer."
    }

    private func show(_ toast: Toast) {
        self.toast = toast
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            if self.toast?.id == toast.id { self.toast = nil }
        }
    }
}

/// The list's rows, flattened from each open window's arrangement, with what decides their look: indent under a
/// workspace, an activity's band. A folded project shows its head alone.
struct SidebarItems {
    let items: [SidebarItem]

    @MainActor
    init(connection: ComputerConnection, folds: [String: Bool]) {
        var items: [SidebarItem] = []
        for project in connection.projects where project.open {
            let arrangement = connection.arrangement(for: project)
            let projectKey = "\(connection.id.uuidString)/\(project.id)"
            let projectFolded = folds[projectKey] ?? false
            items.append(SidebarItem(id: "project-\(project.id)",
                                     content: .projectHead(project, dot: arrangement.dot, folded: projectFolded),
                                     foldKey: projectKey, spacing: (12, 4)))
            guard !projectFolded else { continue }
            if arrangement.isBare {
                items.append(SidebarItem(id: "empty-\(project.id)", content: .emptyPlace))
                continue
            }
            for group in arrangement.groups {
                let key = "\(connection.id.uuidString)/\(project.id)/\(group.id)"
                switch group.head {
                case .plain:
                    items += Self.sections(group, project: project, indent: 0)
                case .workspace(let place), .activity(let place):
                    let folded = folds[key] ?? !group.startsOpen
                    items.append(SidebarItem(id: "ws-\(project.id)-\(group.id)",
                                             content: .workspaceHead(group, place, project, folded: folded),
                                             foldKey: key, spacing: (8, 2)))
                    guard !folded else { continue }
                    for activity in group.activities {
                        items += Self.activity(activity, project: project, connection: connection, folds: folds)
                    }
                    let own = Self.sections(group, project: project, indent: 14)
                    items += own
                    if group.rowCount == 0 {
                        items.append(SidebarItem(id: "empty-\(project.id)-\(group.id)", content: .emptyPlace,
                                                 indent: 14))
                    }
                }
            }
        }
        self.items = items
    }

    private static func sections(_ group: SidebarGroup, project: Project, indent: CGFloat,
                                 band: SidebarItem.Band? = nil) -> [SidebarItem] {
        var items: [SidebarItem] = []
        for (index, section) in group.sections.enumerated() {
            items.append(SidebarItem(id: "label-\(project.id)-\(group.id)-\(section.kind.rawValue)",
                                     content: .sectionLabel(section.kind, first: index == 0),
                                     indent: indent, band: band, spacing: (4, 2)))
            for row in section.rows {
                items.append(SidebarItem(id: "row-\(row.id)", content: .row(row), indent: indent, band: band))
            }
        }
        return items
    }

    @MainActor
    private static func activity(_ group: SidebarGroup, project: Project, connection: ComputerConnection,
                                 folds: [String: Bool]) -> [SidebarItem] {
        guard case .activity(let place) = group.head else { return [] }
        let key = "\(connection.id.uuidString)/\(project.id)/\(group.id)"
        let folded = folds[key] ?? !group.startsOpen
        let band = SidebarItem.Band(id: place.id, color: place.color, edge: .middle)
        var items = [SidebarItem(id: "act-\(project.id)-\(group.id)",
                                 content: .activityHead(group, place, project, folded: folded), foldKey: key,
                                 indent: 14, band: band, spacing: (6, 2))]
        if !folded {
            items += sections(group, project: project, indent: 22, band: band)
            if group.rowCount == 0 {
                items.append(SidebarItem(id: "empty-\(project.id)-\(group.id)", content: .emptyPlace, indent: 22,
                                         band: band))
            }
        }
        // The band's ends round off.
        let count = items.count
        items[0].band?.edge = count == 1 ? .single : .top
        if count > 1 {
            items[count - 1].band?.edge = .bottom
            items[count - 1].spacing.bottom = 8
        }
        return items
    }
}

struct SidebarItem: Identifiable {
    enum Content {
        case projectHead(Project, dot: GroupDot?, folded: Bool)
        case workspaceHead(SidebarGroup, AtelierCore.Layout.Place, Project, folded: Bool)
        case activityHead(SidebarGroup, AtelierCore.Layout.Place, Project, folded: Bool)
        case sectionLabel(SidebarSection.Kind, first: Bool)
        case row(SidebarRow)
        case emptyPlace
    }

    struct Band {
        enum Edge { case top, middle, bottom, single }
        /// The activity's place.
        let id: String
        let color: Int?
        var edge: Edge
    }

    let id: String
    let content: Content
    var foldKey = ""
    var indent: CGFloat = 0
    var band: Band?
    var spacing: (top: CGFloat, bottom: CGFloat) = (4, 4)
}

/// Behind a row: a window head's band in its project's color, an activity's band in its color, and the guide line of
/// the workspace it sits in. As the launch lands they rise with the row (`step`), but an activity's band a plate
/// landed on stays put: each row's part of it registers, and the plate lands on the whole band.
private struct ItemBackground: View {
    let item: SidebarItem
    let step: Int

    var body: some View {
        ZStack(alignment: .leading) {
            if case .projectHead(let project, _, _) = item.content {
                // The window's header, as on the computer: a band of its color behind its head alone, 6 pt past the
                // head's chevron and "+" on either side.
                RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
                    .fill(Aurora.windowBand(project.color))
                    .padding(.horizontal, 16 - 6)
                    .padding(.top, item.spacing.top)
                    .padding(.bottom, item.spacing.bottom)
                    .launchRise(step: step)
            }
            if item.indent > 0 {
                // Under the workspace head's chevron.
                Rectangle()
                    .fill(Aurora.line)
                    .frame(width: 1)
                    .padding(.leading, 16 + 7)
                    .launchRise(step: step)
            }
            if let band = item.band {
                // The desktop's band: the activity's color at 8%, a 10 pt radius, no edge.
                let radius = Aurora.radius
                let top = band.edge == .top || band.edge == .single ? radius : 0
                let bottom = band.edge == .bottom || band.edge == .single ? radius : 0
                let fill = Aurora.projectColor(band.color).opacity(0.08)
                UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                       bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
                    .fill(fill)
                    .launchSurface("band-\(band.id)", part: item.id,
                                   look: LaunchSurfaceLook(radius: radius, fills: [fill], stroke: nil), step: step)
                    .padding(.leading, 16 + 14 - 6)
                    .padding(.trailing, 12)
                    .padding(.top, band.edge == .top || band.edge == .single ? 2 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: Header

/// The computer: its icon carries the connection's state as a dot, its name, and while it isn't online the state's
/// words under the name.
private struct ComputerHeader: View {
    let connection: ComputerConnection
    @Environment(AppModel.self) private var model
    /// When the status last changed: the moment of a reconnect shows its words only once it lasts.
    @State private var since = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                // Only the icon and the words follow the clock (a countdown changes every second), never the name: with
                // more than one computer it is a menu, which must not be rebuilt while open.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    ComputerIcon(platform: connection.computer.platform,
                                 look: ConnectionLook.of(connection.status, now: context.date))
                }
                VStack(alignment: .leading, spacing: 1) {
                    title
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let look = ConnectionLook.of(connection.status, now: context.date)
                        let shows = ConnectionLook.showsWords(connection.status, since: since, now: context.date)
                        Group {
                            if shows {
                                Text(look.words)
                                    .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                                    .foregroundStyle(Aurora.connectionText(look.tone))
                                    .lineLimit(1)
                                    .contentTransition(.numericText())
                                    // The icon reads them: VoiceOver says the state once.
                                    .accessibilityHidden(true)
                                    .transition(.opacity)
                            }
                        }
                        .animation(Aurora.medium, value: shows)
                        .animation(Aurora.medium, value: look.words)
                    }
                }
                // VoiceOver reads the name before the state on the icon.
                .accessibilitySortPriority(1)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .contain)
            .launchRise(step: 1)
        }
        .padding(.top, 4)
        .onChange(of: connection.status) { since = Date() }
    }

    /// The computer's name; with more than one paired, a menu that switches between them.
    @ViewBuilder
    private var title: some View {
        if model.computers.count > 1 {
            Menu {
                ForEach(model.computers) { computer in
                    Button {
                        model.select(computer.id)
                    } label: {
                        if computer.id == connection.id {
                            Label(computer.name, systemImage: "checkmark")
                        } else {
                            Text(computer.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    name
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Aurora.text4)
                }
            }
        } else {
            name
        }
    }

    private var name: some View {
        Text(connection.computer.name)
            .font(AuroraFont.ui(27, .semibold, relativeTo: .largeTitle))
            .foregroundStyle(Aurora.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityIdentifier("computer-name")
    }
}

/// The computer's icon with the connection's state as a dot on its corner: it breathes three times when the app starts
/// trying, then rests (motion stays finite, however long the computer is away). VoiceOver reads the state, after the
/// computer's name.
private struct ComputerIcon: View {
    let platform: String?
    let look: ConnectionLook
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Each step plays the breaths once.
    @State private var breaths = 0
    private static let breath: [Double] = [1, 0.35, 1, 0.35, 1, 0.35, 1]

    var body: some View {
        Image(systemName: platform == "win32" ? "pc" : "laptopcomputer")
            .font(.system(size: 24, weight: .medium))
            .foregroundStyle(look.tone == .paused ? Aurora.text3 : Aurora.violetLight)
            .frame(width: 40, height: 40)
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(Aurora.connection(look.tone))
                    .phaseAnimator(Self.breath, trigger: breaths) { dot, opacity in
                        dot.opacity(opacity)
                    } animation: { _ in
                        .easeInOut(duration: 0.6)
                    }
                    .frame(width: 10, height: 10)
                    // A cutout in the page's color parts the dot from the glyph.
                    .background(Circle().fill(Aurora.bg0).padding(-2.5))
                    .offset(x: -1, y: -8)
            }
            .onAppear(perform: breathe)
            .onChange(of: look.breathing) { breathe() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(look.words)
            .accessibilityIdentifier("connection-status")
    }

    private func breathe() {
        guard look.breathing, !reduceMotion else { return }
        breaths += 1
    }
}

/// The connection's state in a word or two, with its dot: over a terminal while it isn't online.
struct ConnectionPill: View {
    let connection: ComputerConnection

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let look = ConnectionLook.of(connection.status, now: context.date)
            let tint = Aurora.connection(look.tone)
            Pill(tint: tint) {
                if look.breathing {
                    BrandSpinner(size: 11, lineWidth: 1.8)
                } else {
                    Circle().fill(tint).frame(width: 7, height: 7).shadow(color: tint.opacity(0.8), radius: 4)
                }
                Text(look.words)
                    .contentTransition(.numericText())
            }
            .animation(Aurora.medium, value: look.words)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("connection-status")
    }
}

/// The windows the computer knows but hasn't open, to open there: each with what still runs in it.
private struct OpenWindowMenu: View {
    let projects: [Project]
    let running: (Project) -> Int
    let open: (Project) -> Void

    var body: some View {
        Menu("Open Window", systemImage: "macwindow") {
            ForEach(projects) { project in
                Button { open(project) } label: {
                    Text(project.name)
                    let n = running(project)
                    if n > 0 { Text("\(n) still running") }
                }
                .accessibilityIdentifier("open-window-\(project.id)")
            }
        }
        .accessibilityIdentifier("open-window")
    }
}

/// No window open on the computer: the ones it knows, to open there.
private struct NoWindows: View {
    let computer: String
    let projects: [Project]
    let running: (Project) -> Int
    let online: Bool
    let open: (Project) -> Void

    var body: some View {
        MessageView(symbol: "macwindow", title: "No windows open",
                    message: "Open one here, or in Atelier on \(computer), and it shows up.") {
            Menu {
                ForEach(projects) { project in
                    Button { open(project) } label: {
                        Text(project.name)
                        let n = running(project)
                        if n > 0 { Text("\(n) still running") }
                    }
                    .accessibilityIdentifier("open-window-\(project.id)")
                }
            } label: {
                Label("Open a Window", systemImage: "macwindow")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!online || projects.isEmpty)
            .accessibilityIdentifier("open-a-window")
        }
        .accessibilityIdentifier("no-windows")
    }
}

/// A workspace or an activity the user asked to close, with what its question says.
struct PlaceCloseRequest: Identifiable {
    let project: Project
    let close: PlaceClose
    /// The Claude sessions and the terminals in it (its activities' too, for a workspace).
    let sessions: Int
    let terminals: Int
    /// A workspace's activities, which a move takes along.
    let activities: Int
    var id: String { close.place.id }
}

/// A close's question, presented from the row it is about (a popover pointing at it where there is room).
struct CloseDialog<Item>: ViewModifier {
    struct Choice {
        let title: String
        let id: String
        var destructive = false
        let action: (Item) -> Void
    }

    let title: String
    let message: String
    let choices: [Choice]
    @Binding var item: Item?

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }),
                                   titleVisibility: .visible, presenting: item) { item in
            ForEach(choices, id: \.id) { choice in
                Button(choice.title, role: choice.destructive ? .destructive : nil) { choice.action(item) }
                    .accessibilityIdentifier(choice.id)
            }
        } message: { _ in
            Text(message)
        }
    }
}

/// Until the first state arrives: a head and a few rows in the shape of the real ones (a tile, a name, a second
/// line), pulsing gently; still under Reduce Motion.
private struct LoadingRows: View {
    @State private var shimmer = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            RoundedRectangle(cornerRadius: 4).fill(Aurora.bg3).frame(width: 120, height: 12)
                .padding(.vertical, 12)
            ForEach([0.62, 0.48, 0.7], id: \.self) { width in
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Aurora.bg3)
                        .frame(width: RowMetrics.avatar, height: RowMetrics.avatar)
                    VStack(alignment: .leading, spacing: 9) {
                        Capsule().fill(Aurora.bg3).frame(height: 11)
                            .containerRelativeFrame(.horizontal) { length, _ in length * width }
                        Capsule().fill(Aurora.bg2).frame(width: 110, height: 9)
                    }
                    .padding(.top, 4)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 10)
            }
        }
        .opacity(shimmer ? 0.5 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever()) { shimmer = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading sessions")
        .accessibilityIdentifier("loading-sessions")
    }
}

/// The computer removed this device, changed identity, or turned remote access off.
private struct StoppedCard: View {
    let connection: ComputerConnection
    let problem: ComputerConnection.Problem
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let name = connection.computer.name
        Group {
            switch problem {
            case .removed:
                MessageView(symbol: "iphone.slash", tint: Aurora.error, title: "This \(UIDevice.current.model) is no longer paired",
                            message: "\(name) removed it. Pair again to use \(name) from here.") {
                    Button("Pair again") { pairAgain() }.buttonStyle(PrimaryButtonStyle())
                    Button("Forget \(name)", role: .destructive) { model.unpair(connection.id) }
                        .buttonStyle(SecondaryButtonStyle())
                }
            case .identityChanged:
                MessageView(symbol: "exclamationmark.shield.fill", tint: Aurora.error, title: "\(name) changed identity",
                            message: "It answered with another key than the one paired. If Atelier's iPhone access was reset there, pair again; otherwise someone may be impersonating it.") {
                    Button("Pair again") { pairAgain() }.buttonStyle(PrimaryButtonStyle())
                    Button("Forget \(name)", role: .destructive) { model.unpair(connection.id) }
                        .buttonStyle(SecondaryButtonStyle())
                }
            case .remoteAccessOff:
                MessageView(symbol: "iphone.slash", tint: Aurora.waiting, title: "Remote access is off",
                            message: "Turn on “Allow access from iPhone” in Atelier's settings on \(name).") {
                    Button("Try again") { connection.retry() }.buttonStyle(PrimaryButtonStyle())
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
    }

    private func pairAgain() {
        router.pairingAnotherPath = []
        router.pairingAnother = true
    }
}

// MARK: Toasts

struct Toast: Equatable, Identifiable {
    let id = UUID()
    let symbol: String
    let tint: Color
    let text: String
}

struct ToastView: View {
    let toast: Toast

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(toast.tint)
            Text(toast.text)
                .font(AuroraFont.ui(15, .medium, relativeTo: .subheadline))
                .foregroundStyle(Aurora.text)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(Capsule().fill(Aurora.bgFloat))
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
        .shadow(color: Aurora.shade(0.45), radius: 18, y: 8)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("toast")
    }
}

// MARK: Layout environment

extension EnvironmentValues {
    /// The window's trailing safe area holds the system's status column: toolbar actions sit there, in a rail.
    @SwiftUI.Entry var actionRail = false
    /// The rail's width: the trailing safe area.
    @SwiftUI.Entry var railWidth: CGFloat = 0
    /// The list and the terminal side by side.
    @SwiftUI.Entry var isSplit = false
    /// Debug's `-ForceSplit`: side by side on any window 700 pt wide, whatever its size class (a phone in
    /// landscape, for the split screen's tests and screenshots).
    @SwiftUI.Entry var forceSplit = false
}
