import AtelierCore
import SwiftUI

/// Where a new session should start: chosen in the sheet, or given by the "+" that opened it.
struct NewSessionTarget: Hashable {
    var project: String?
    /// A workspace or activity of the project's layout.
    var place: String?
    /// What the menu item chose: a Claude session or a terminal.
    var kind: SessionKind = .claude
    /// The accessibility identifier of the head's "+" where the new session's dot sets off: the one that opened the
    /// sheet (More Options…), or the one a session started at once from; none for the toolbar's, a link or a head's
    /// context menu (the dot leaves from the toolbar's).
    var origin: String?
    /// For a session started at once from a head (its "+", or the head's context menu): that head's "+", busy until
    /// the computer answers.
    var plus: String?
    /// The sheet was opened from a head (its "+", or its context menu's More Options…): the place is the one the
    /// person tapped, so the sheet offers no other places to start in.
    var fromHead = false
}

/// What the sheet pushes to change one of its choices.
private enum NewSessionPicker: Hashable {
    case place, account
}

/// The New session sheet, already filled, two taps from a "+" (it, then Start). The place: one given by a head or a
/// link, else where the person was last (this device's memory), else the first open window's workspace in front.
/// The account, for a Claude session with more than one: the one most sessions of that place use, else the nearest
/// ones', else the default (`NewSessionContext.suggestedAccount`); one picked by hand stays as the place changes. Each
/// choice says why; its row opens its picker. An optional name, typed only once the person taps its field: the keyboard
/// never comes up by itself, so Start stays one tap away. Start starts it as Atelier's own New Session would there,
/// then names it; from the bar's "+", a recent place below starts there at once, on the same rules.
struct NewSessionSheet: View {
    let connection: ComputerConnection
    let target: NewSessionTarget
    /// Where the person was on this computer, most recent first (`RecentPlacesStore`).
    let memory: [PlaceRef]
    /// The new session's id and the place it started in, once the computer has created it: told even after the sheet
    /// has gone (the request was out), so the caller decides whether the sheet goes and the session opens. A failure
    /// shows in the sheet alone.
    let onCreated: (String, PlaceRef) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Router.self) private var router
    @State private var kind = SessionKind.claude
    /// The computer's accounts came, or a link's wait went by without them (a computer that lists none).
    @State private var accountsWaitOver = false
    /// The place picked in its picker; nil: the one the sheet chose (`chosenPlace`).
    @State private var pickedPlace: PlaceRef?
    /// The place the sheet chose and the recent places it offered, as first shown. They hold still while the sheet is
    /// up, so nothing a tap aims at moves under it when the computer changes (a session elsewhere replying, the
    /// workspace in front changing): each is taken the first time it resolves (`settle`). A window shown before its
    /// layout came gets its workspace in front, and the places offered again, once that layout comes. A place gone
    /// since is dropped: the pills only lose one, never move or gain one.
    @State private var chosenPlace: PlaceRef?
    @State private var offered: [PlaceRef]?
    /// The account picked by hand (its picker, or "Use <other>"); nil: the one the place suggests.
    @State private var pickedAccount: String?
    /// The new session's name as typed; blank: the computer's automatic one.
    @State private var name = ""
    @FocusState private var naming: Bool
    @State private var starting: Starting?
    @State private var error: String?
    @State private var path: [NewSessionPicker] = []

    /// What is being started, while the computer starts it: from Start, or from a recent place.
    private enum Starting: Equatable {
        case sheet
        case recent(PlaceRef)
    }

    init(connection: ComputerConnection, target: NewSessionTarget, memory: [PlaceRef],
         onCreated: @escaping (String, PlaceRef) -> Void) {
        self.connection = connection
        self.target = target
        self.memory = memory
        self.onCreated = onCreated
        _kind = State(initialValue: target.kind)
    }

    private var online: Bool { connection.status == .online }

    /// A Claude session waits for the computer's accounts, which come with `usage` after the state: until then the
    /// place's account can't be told, and Start and the recent places would start it on the default one. A computer
    /// that lists none within a link's wait is taken to have none. A terminal never waits.
    private var accountsDue: Bool { kind == .claude && connection.accounts.isEmpty && !accountsWaitOver }

    /// The place a new session starts in now: the one picked, else the one the sheet chose as it came up.
    private func place(in context: NewSessionContext) -> PlaceRef? {
        if let pickedPlace, let ref = context.resolved(pickedPlace) { return ref }
        if let chosenPlace, let ref = context.resolved(chosenPlace) { return ref }
        return choice(in: context)
    }

    /// The sheet's own choice from what the computer lists now: the given place, else where the person was last, else
    /// the first open window's workspace in front. With no open window, the first project listed (its window opens).
    private func choice(in context: NewSessionContext) -> PlaceRef? {
        let given = target.project.map { PlaceRef(project: $0, place: target.place) }
        return context.suggestedPlace(given: given, memory: memory)?.ref
            ?? context.projects.first.flatMap { context.resolved(PlaceRef(project: $0.id)) }
    }

    /// Takes the sheet's choice and its recent places the first time they resolve, then holds them: as the sheet comes
    /// up, and as the computer's projects and layouts change while there is still nothing to hold.
    private func settle() {
        let context = NewSessionContext(connection)
        if let chosenPlace, let ref = context.resolved(chosenPlace) {
            // A window shown before its layout came: its workspace in front, and the places offered again with it.
            if chosenPlace.place == nil, ref.place != nil {
                self.chosenPlace = ref
                offered = nil
            }
        } else {
            // Nothing chosen yet, or the place chosen is gone.
            chosenPlace = choice(in: context)
        }
        if offered == nil, let chosenPlace {
            offered = context.recentPlaces(memory: memory, excluding: chosenPlace)
        }
    }

    /// Where the person was last, if it is still there to start in.
    private func last(in context: NewSessionContext) -> PlaceRef? {
        context.suggestedPlace(given: nil, memory: memory).flatMap { $0.reason == .lastUsed ? $0.ref : nil }
    }

    /// The account a Claude session in `place` runs as: the one picked by hand, else the one the place suggests. nil
    /// for a terminal, or before the computer has listed its accounts (nothing starts then: `accountsDue`).
    private func account(for place: PlaceRef, in context: NewSessionContext) -> Account? {
        guard kind == .claude else { return nil }
        if let pickedAccount, let picked = connection.accounts.first(where: { $0.id == pickedAccount }) {
            return picked
        }
        return context.suggestedAccount(for: place)?.account
    }

    var body: some View {
        let context = NewSessionContext(connection)
        let place = self.place(in: context)
        let account = place.flatMap { self.account(for: $0, in: context) }
        NavigationStack(path: $path) {
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let place, let facts = PlaceFacts(place, in: context) {
                            nameField(facts, context: context)
                                .sheetCascade(step: 0)
                            choices(facts, account: account, context: context)
                            if let account, let other = nearLimit(account, context: context) {
                                NearLimitLine(account: account, other: other) {
                                    withAnimation(Aurora.fast) { pickedAccount = other.id }
                                }
                                .sheetCascade(step: 3)
                                .transition(.opacity)
                            }
                            startButton(facts, context: context)
                            // Right under Start and above the recent places, next to what was tapped: below the pills
                            // it would fall under the half-height sheet's edge.
                            refusal
                            // From a head the place is the one tapped: no other places to start in.
                            if !target.fromHead { recents(excluding: place, context: context) }
                        } else {
                            refusal
                        }
                    }
                    .padding(16)
                    .arrivesFromChosenSide(selection: kind, order: [.claude, .terminal])
                    .animation(Aurora.medium, value: kind)
                    .animation(Aurora.medium, value: pickedPlace)
                    .animation(Aurora.medium, value: pickedAccount)
                }
                // A refusal comes into view: in the half-height sheet's longest case (a name field, the near-limit line)
                // it is below the sheet's edge.
                .onChange(of: error) { _, error in
                    guard error != nil else { return }
                    withAnimation(Aurora.medium) { scroller.scrollTo(Self.refusalID, anchor: .bottom) }
                }
            }
            // The kind stays in view while the sheet scrolls.
            .safeAreaInset(edge: .top, spacing: 0) {
                KindPicker(kind: $kind)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
                    .background(Aurora.bg1)
            }
            .background(Aurora.bg1.ignoresSafeArea())
            .navigationTitle(kind == .claude ? "New session" : "New terminal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .toolbarBackground(Aurora.bg1, for: .navigationBar)
            .navigationDestination(for: NewSessionPicker.self) { picker in
                switch picker {
                case .place:
                    PlacePicker(context: context, current: place, last: last(in: context)) { ref in
                        pickedPlace = ref
                        path.removeAll()
                    }
                case .account:
                    AccountPicker(accounts: connection.accounts, current: account?.id) { picked in
                        pickedAccount = picked.id
                        path.removeAll()
                    }
                }
            }
        }
        // A refusal is said aloud as it shows: VoiceOver may be elsewhere in the sheet.
        .onChange(of: error) { _, error in
            if let error { AccessibilityNotification.Announcement(error).post() }
        }
        .sheetDepth(detents: [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .onAppear(perform: settle)
        .onChange(of: connection.projects) { settle() }
        .onChange(of: connection.layouts) { settle() }
        .task {
            _ = await router.waitForAccounts(on: connection, until: ContinuousClock.now + router.linkWait)
            accountsWaitOver = true
        }
        .sensoryFeedback(.selection, trigger: kind)
        .sensoryFeedback(.selection, trigger: pickedPlace)
        .sensoryFeedback(.selection, trigger: pickedAccount)
    }

    // MARK: The name

    /// The new session's name, optional: blank leaves the computer's automatic one. Never focused by itself; Return
    /// starts, as Start does.
    private func nameField(_ facts: PlaceFacts, context: NewSessionContext) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "character.cursor.ibeam")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(naming ? Aurora.violetSoft : Aurora.text4)
                .frame(width: 22)
                .accessibilityHidden(true)
            TextField(kind == .claude ? "Session name (optional)" : "Terminal name (optional)", text: $name)
                .font(AuroraFont.ui(16, .medium, relativeTo: .body))
                .foregroundStyle(Aurora.text)
                .tint(Aurora.violetSoft)
                .focused($naming)
                .submitLabel(.go)
                .onSubmit { start(in: facts.ref, from: .sheet, context: context) }
                .textInputAutocapitalization(.sentences)
                .autocorrectionDisabled()
                .onChange(of: name) {
                    // Atelier takes 60 characters at most.
                    if name.utf16.count > DeviceMessage.nameLimit { name = String(name.prefix(DeviceMessage.nameLimit)) }
                }
                .accessibilityIdentifier("new-session-name")
            if !name.isEmpty {
                Button { name = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Aurora.text4)
                }
                .buttonStyle(HeadButtonStyle())
                .accessibilityLabel("Clear the name")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bg2))
        .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
            .strokeBorder(naming ? Aurora.violetSoft.opacity(0.55) : Aurora.line, lineWidth: 1))
        .shadow(color: naming ? Aurora.violet.opacity(0.18) : .clear, radius: 10)
        .animation(Aurora.fast, value: naming)
        .animation(Aurora.fast, value: name.isEmpty)
    }

    // MARK: The choices

    /// One card: the place, then (a Claude session with a choice of accounts) the account. Each row opens its picker.
    private func choices(_ facts: PlaceFacts, account: Account?, context: NewSessionContext) -> some View {
        VStack(spacing: 0) {
            placeRow(facts, context: context)
                .sheetCascade(step: 1)
            if let account, connection.accounts.count > 1 {
                Divider().overlay(Aurora.lineSoft).padding(.leading, 62)
                accountRow(account, place: facts.ref, context: context)
                    .sheetCascade(step: 2)
                    .transition(.opacity)
            }
        }
        .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bg2))
        .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
            .strokeBorder(Aurora.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
    }

    /// Under the place's name: what holds it, then why it is the one (where the person was last, or in front), or
    /// that its window opens.
    private func placeNotes(_ facts: PlaceFacts, context: NewSessionContext) -> [String] {
        if facts.closed { return ["opens its window"] }
        let why: String? = if facts.ref == last(in: context) {
            "where you were last"
        } else if facts.glyph != .window, context.resolved(PlaceRef(project: facts.ref.project)) == facts.ref {
            "in front"
        } else {
            nil
        }
        return [facts.path, why].compactMap { $0 }
    }

    private func placeRow(_ facts: PlaceFacts, context: NewSessionContext) -> some View {
        let notes = placeNotes(facts, context: context)
        return Button { path.append(.place) } label: {
            ChoiceRow(title: facts.name,
                      titleColor: facts.glyph == .window ? Aurora.projectName(facts.color) : Aurora.text,
                      subtitle: notes.joined(separator: " · ")) {
                ChoiceTile(color: facts.tint) { PlaceGlyph(facts: facts, size: 20) }
            } trailing: {
                EmptyView()
            }
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel((["Place", facts.name] + notes).joined(separator: ", "))
        .accessibilityHint("Choose where it starts")
        .accessibilityIdentifier("new-session-place")
    }

    /// Why the account is the one: most sessions of the place use it, or the nearest ones in its workspace, or it is
    /// the default.
    private func accountNote(_ account: Account, place: PlaceRef, context: NewSessionContext) -> String? {
        let suggested = context.suggestedAccount(for: place)
        if let suggested, suggested.account.id == account.id {
            return switch suggested.reason {
            case .sharedHere: "like the other sessions here"
            case .sharedNearby(let workspace) where !workspace.isEmpty: "like the sessions in \(workspace)"
            case .sharedNearby: "like the sessions nearby"
            case .defaultAccount: "default"
            }
        }
        return account.isDefault ? "default" : nil
    }

    private func accountRow(_ account: Account, place: PlaceRef, context: NewSessionContext) -> some View {
        let note = accountNote(account, place: place, context: context)
        let window = account.liveFiveHour(now: Date().timeIntervalSince1970 * 1000)
        return Button { path.append(.account) } label: {
            ChoiceRow(title: account.name, titleColor: Aurora.text, subtitle: note ?? "") {
                AccountGlyph(account: account)
            } trailing: {
                if let window { FiveHourMeter(window: window) }
            }
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel((["Account", account.name, note, window.map { FiveHourMeter.spoken($0.pct) }]
            .compactMap { $0 }).joined(separator: ", "))
        .accessibilityHint("Choose the account it runs as")
        .accessibilityIdentifier("new-session-account")
    }

    /// The other account to offer when `account` has used 90% or more of its 5-hour window (still running) and
    /// another is under that. Only offered, never switched to.
    private func nearLimit(_ account: Account, context: NewSessionContext) -> Account? {
        guard connection.accounts.count > 1,
              account.liveFiveHour(now: Date().timeIntervalSince1970 * 1000) != nil else { return nil }
        return context.accountToOffer(instead: account)
    }

    // MARK: Starting

    private static let refusalID = "new-session-refusal"

    /// Why the computer didn't start it, in its own words.
    @ViewBuilder
    private var refusal: some View {
        if let error {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(AuroraFont.ui(15, relativeTo: .footnote))
                .foregroundStyle(Aurora.textError)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(error)
                .accessibilityIdentifier("new-session-error")
                .id(Self.refusalID)
                .transition(.opacity)
        }
    }

    private func startButton(_ facts: PlaceFacts, context: NewSessionContext) -> some View {
        Button { start(in: facts.ref, from: .sheet, context: context) } label: {
            HStack(spacing: 10) {
                if starting == .sheet {
                    BrandSpinner(size: 16, lineWidth: 2)
                } else {
                    // Not "terminal": an image's symbol name is its identifier, and that one is the terminal's.
                    Image(systemName: kind == .claude ? "sparkle" : "apple.terminal")
                        .font(.system(size: 15, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(starting == .sheet ? "Starting…"
                     : kind == .claude ? "Start in \(facts.name)" : "Open terminal in \(facts.name)")
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 12)
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(starting != nil || !online || accountsDue)
        .accessibilityIdentifier("new-session-start")
    }

    /// Or start in: up to three other places the person was lately, or where the computer's sessions were active
    /// last, as offered when the sheet came up (`offered`); a tap starts there at once, as Start would. A place gone
    /// since (closed, removed, or now the one chosen) is left out.
    @ViewBuilder
    private func recents(excluding place: PlaceRef, context: NewSessionContext) -> some View {
        let places = (offered ?? context.recentPlaces(memory: memory, excluding: place))
            .filter { $0 != place && context.resolved($0) == $0 }
            .compactMap { PlaceFacts($0, in: context) }
            .filter { !$0.closed }
        if !places.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Or start in").sectionLabelStyle().padding(.leading, 4)
                FlowRow(spacing: 8) {
                    ForEach(Array(places.enumerated()), id: \.element.ref) { index, facts in
                        RecentPill(facts: facts, starting: starting == .recent(facts.ref)) {
                            start(in: facts.ref, from: .recent(facts.ref), context: context)
                        }
                        .disabled(starting != nil || !online || accountsDue)
                        .sheetCascade(step: 4 + index)
                    }
                }
            }
        }
    }

    /// Starts `kind` in `place`, from `source`: a Claude session on the account the place takes (`account(for:)`),
    /// then, when a name was typed, names it as Atelier's Rename does. A name the computer refuses leaves the session
    /// started, unnamed, and says so.
    private func start(in place: PlaceRef, from source: Starting, context: NewSessionContext) {
        guard starting == nil, !accountsDue, online else { return }
        let kind = self.kind
        // The default account is what Atelier uses anyway: only another one is named.
        let named = account(for: place, in: context).flatMap { $0.isDefault ? nil : $0.id }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        naming = false
        withAnimation(Aurora.fast) {
            starting = source
            error = nil
        }
        Task {
            do {
                let id = try await connection.create(project: place.project, kind: kind, place: place.place,
                                                     account: named)
                if !title.isEmpty {
                    do {
                        try await connection.rename(id, to: title)
                    } catch {
                        router.announce(Toast(symbol: "exclamationmark.triangle.fill", tint: Aurora.textError,
                                              text: "Started, but the name didn't take. Rename it from its row."))
                    }
                }
                onCreated(id, place)
            } catch RequestError.host(_, let message) {
                withAnimation { error = message.isEmpty ? "The computer couldn't start it." : message }
            } catch {
                withAnimation { self.error = "Couldn't reach the computer. Try again." }
            }
            starting = nil
        }
    }
}

/// Claude session or Terminal, as a two-segment control.
private struct KindPicker: View {
    @Binding var kind: SessionKind

    var body: some View {
        LiquidSegmented(selection: $kind, segments: [
            (SessionKind.claude, "Claude session", "sparkle", "kind-claude"),
            (SessionKind.terminal, "Terminal", "terminal", "kind-terminal"),
        ])
    }
}

/// One of the sheet's choices: its tile, its name and why, what it adds (the account's meter), and the chevron to its
/// picker. At the largest text sizes what it adds goes under its name, which keeps the width.
private struct ChoiceRow<Tile: View, Trailing: View>: View {
    let title: String
    let titleColor: Color
    let subtitle: String
    @ViewBuilder let tile: Tile
    @ViewBuilder let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        HStack(spacing: 12) {
            tile
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AuroraFont.ui(16, .semibold, relativeTo: .body))
                    .foregroundStyle(titleColor)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(AuroraFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text3)
                }
                if stacked { trailing.padding(.top, 4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !stacked { trailing }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Aurora.text4)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }
}

/// The chosen account has nearly used its 5-hour limit: said in amber, with the other account one tap away (under
/// the words at the largest text sizes).
private struct NearLimitLine: View {
    let account: Account
    let other: Account
    let use: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    // Read each time: they follow the look worn.
    private static var fill: Color { Aurora.waiting.opacity(0.08) }
    private static var stroke: Color { Aurora.waiting.opacity(0.3) }

    /// Built as a plain string: a number interpolated into a SwiftUI string is formatted for the locale.
    private var words: String {
        "\(account.name) has used \(Int((account.fiveHour?.pct ?? 0).rounded()))% of its 5-hour limit."
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(Aurora.waiting).frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                // A word joiner after the hyphen: "5-hour" never breaks there.
                Text(verbatim: words.replacingOccurrences(of: "5-hour", with: "5-\u{2060}hour"))
                    .font(AuroraFont.ui(13.5, .medium, relativeTo: .footnote))
                    .foregroundStyle(Aurora.waiting)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(words)
                    .accessibilityIdentifier("new-session-warning")
            }
            Button(action: use) {
                Text("Use \(other.name)")
                    .font(AuroraFont.ui(13.5, .semibold, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                    .padding(.horizontal, 13)
                    .frame(minHeight: 34)
                    .background(Capsule().fill(Aurora.bg3))
                    .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(RowButtonStyle())
            .fixedSize()
            .accessibilityIdentifier("new-session-use-other")
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous).fill(Self.fill))
        .overlay(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
            .strokeBorder(Self.stroke, lineWidth: 1))
    }
}

/// A recent place to start in at once: its glyph (a spinner while it starts) and its name.
private struct RecentPill: View {
    let facts: PlaceFacts
    let starting: Bool
    let start: () -> Void

    var body: some View {
        Button(action: start) {
            HStack(spacing: 8) {
                if starting {
                    BrandSpinner(size: 15, lineWidth: 2)
                } else {
                    PlaceGlyph(facts: facts, size: 17)
                }
                Text(facts.name)
                    .font(AuroraFont.ui(15, .medium, relativeTo: .subheadline))
                    .foregroundStyle(facts.glyph == .window ? Aurora.projectName(facts.color) : Aurora.text)
                    .lineLimit(1)
            }
            .padding(.leading, 12)
            .padding(.trailing, 15)
            .frame(minHeight: 44)
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((["Start in \(facts.name)", facts.path].compactMap { $0 }).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("new-session-recent-\(facts.ref.place ?? facts.ref.project)")
    }
}

/// A pill's capsule, a step brighter while pressed.
private struct PillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Capsule().fill(configuration.isPressed ? Aurora.bg3 : Aurora.bg2))
            .overlay(Capsule().strokeBorder(configuration.isPressed ? Aurora.lineStrong : Aurora.line, lineWidth: 1))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.5)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}
