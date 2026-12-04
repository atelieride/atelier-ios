import AtelierCore
import SwiftUI

/// Where the Changes sheet's own stack goes: one file's lines, by the key the computer gave it.
enum ChangesRoute: Hashable {
    case file(String)
}

/// One session's changes, as the computer's Changes lists them: the project's changed files narrowed to a scope (the
/// session's own, always first on opening; its activity, its workspace or the whole project on request), each with who
/// changed it and its lines, grouped by repository when there are several. A tap reads a file's changed lines. Read
/// only: nothing here touches the files or git. It follows the computer while it is up (the counts in `state`) and
/// reads again on a pull. `shown` stands in once the computer no longer lists the session.
struct ChangesSheet: View {
    let connection: ComputerConnection
    let shown: Session
    @State private var model: ChangesModel
    @State private var path: [ChangesRoute] = []
    /// The last state that wasn't a read under way: a notice stays on screen while the sheet reads again (after Open
    /// Window, Try Again or a pull) rather than blinking out.
    @State private var settled: ChangesModel.State?
    /// Why the last pull couldn't read the changes again: said over the list, which stays as it was, until dismissed
    /// or until a read brings the list back.
    @State private var refreshFailure: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.motionReduced) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize

    init(connection: ComputerConnection, shown: Session) {
        self.connection = connection
        self.shown = shown
        // One model per presentation: every opening starts on the session's own files.
        _model = State(initialValue: ChangesModel(connection: connection, project: shown.project, session: shown.id))
    }

    private var session: Session { connection.sessions.first { $0.id == shown.id } ?? shown }
    private var project: Project? { connection.projects.first { $0.id == shown.project } }

    /// What the sheet shows: the model's state, except that a read under way keeps the last answer in view.
    private var displayed: ChangesModel.State {
        if model.state == .loading, let settled { return settled }
        return model.state
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Aurora.bg1.ignoresSafeArea())
                .animation(reduced ? nil : Aurora.medium, value: phase)
                .overlay(alignment: .bottom) {
                    if let refreshFailure {
                        RefreshFailedNotice(message: refreshFailure) { self.refreshFailure = nil }
                            .padding(.bottom, 10)
                            .transition(reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(reduced ? Aurora.fast : Aurora.medium, value: refreshFailure)
                .sensoryFeedback(.error, trigger: refreshFailure) { _, new in new != nil }
                .navigationTitle("Changes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) { title }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("changes-done")
                    }
                }
                .toolbarBackground(Aurora.bg1, for: .navigationBar)
                .navigationDestination(for: ChangesRoute.self) { route in
                    switch route {
                    case .file(let key):
                        FileDiffScreen(model: model, connection: connection, start: key)
                    }
                }
        }
        // Read on opening, and again whenever the computer comes back online while the sheet is up.
        .task(id: connection.status == .online) { await model.load() }
        // Read again as the project's or the session's counts change.
        .task { await model.follow() }
        .onChange(of: model.state, initial: true) { _, state in
            if state != .loading { settled = state }
            // A read brought something new: what the notice said no longer holds.
            if refreshFailure != nil, state != .loading { refreshFailure = nil }
        }
        // A scope the session no longer offers (its activity closed meanwhile) gives way to the session's own.
        .onChange(of: model.choices) { _, choices in
            if !choices.contains(where: { $0.scope == model.scope }) { model.scope = .session(shown.id) }
        }
        .sensoryFeedback(.selection, trigger: model.scope)
        .sheetDepth(detents: [.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .accessibilityIdentifier("changes-sheet")
    }

    // MARK: Title

    /// "Changes", and under it whose: the session, then its project in its color.
    private var title: some View {
        VStack(spacing: 1) {
            Text("Changes")
                .font(AuroraFont.ui(16, .semibold, relativeTo: .headline))
                .foregroundStyle(Aurora.text)
            HStack(spacing: 4) {
                Text(session.title)
                    .foregroundStyle(Aurora.text3)
                    .truncationMode(.tail)
                if let project {
                    Text(verbatim: "·").foregroundStyle(Aurora.text4)
                    Text(project.name)
                        .font(AuroraFont.ui(12.5, .medium, relativeTo: .caption))
                        .foregroundStyle(Aurora.projectName(project.color, else: Aurora.text3))
                        .layoutPriority(1)
                }
            }
            .font(AuroraFont.ui(12.5, relativeTo: .caption))
            .lineLimit(1)
        }
        // The bar keeps its height: past this size the two lines would be cut.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Changes", session.title, project?.name].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("changes-title")
    }

    // MARK: Content

    /// The model's state, as one value that changes only when what shows changes kind (for the crossfade).
    private var phase: Int {
        switch displayed {
        case .loading: 0
        case .loaded: 1
        case .closedWindow: 2
        case .needsUpdate: 3
        case .failed: 4
        }
    }

    @ViewBuilder private var content: some View {
        switch displayed {
        case .loading:
            PatientProgress(text: "Reading the changes…", id: "changes-loading")
                .transition(.opacity)
        case .loaded(let list):
            files(list)
                .transition(.opacity)
        case .closedWindow:
            CenteredScroll(refresh: { await model.load() }) {
                ChangesNotice(symbol: "macwindow", title: "\(project?.name ?? "The project")'s window is closed",
                              message: "Open this project's window on the computer to see its changes.",
                              id: "changes-closed") {
                    OpenWindowButton(connection: connection, project: shown.project) { await model.load() }
                }
            }
            .transition(.opacity)
        case .needsUpdate:
            CenteredScroll(refresh: { await model.load() }) {
                ChangesNotice(symbol: "arrow.down.circle", title: "Changes need a newer Atelier",
                              message: "Update Atelier on the computer to see changes here.", id: "changes-update")
            }
            .transition(.opacity)
        case .failed(let message):
            CenteredScroll(refresh: { await model.load() }) {
                ChangesNotice(symbol: "exclamationmark.triangle", tint: Aurora.error,
                              title: "Couldn't read the changes", message: message, id: "changes-failed") {
                    RetryButton(id: "changes-retry") { await model.load() }
                }
            }
            .transition(.opacity)
        }
    }

    /// The scope, the branch and the totals above the list of files; the files by repository; what the computer left
    /// out at the end.
    private func files(_ list: ChangeList) -> some View {
        let files = model.files
        let groups = Self.groups(files, in: list)
        let leftOut = Self.leftOut(list, scope: model.scope)
        return List {
            // The scope, the branch and the totals head the first section, so they scroll away with the files and
            // leave the room to them (at the largest text sizes above all).
            Section {
                if files.isEmpty {
                    Text(verbatim: "No changes in \(scopeTitle).")
                        .font(AuroraFont.ui(15, relativeTo: .body))
                        .foregroundStyle(Aurora.text3)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                        .sheetCascade(step: 1)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("changes-empty")
                } else if let first = groups.first {
                    rows(first, from: 0)
                }
            } header: {
                VStack(alignment: .leading, spacing: 18) {
                    header(files, in: list)
                        .sheetCascade(step: 0)
                    if groups.count > 1, let repo = groups.first?.repo { RepoHeader(repo: repo) }
                }
                .textCase(nil)
                .listRowInsets(Self.headInsets)
            }
            ForEach(Array(groups.enumerated().dropFirst()), id: \.element.id) { section, group in
                Section {
                    rows(group, from: Self.offset(of: section, in: groups))
                } header: {
                    if let repo = group.repo {
                        RepoHeader(repo: repo).listRowInsets(Self.headInsets)
                    }
                }
            }
            if leftOut > 0 {
                Text(verbatim: "\(leftOut) more on the computer")
                    .font(AuroraFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text4)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("changes-more")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(14)
        .environment(\.defaultMinListRowHeight, 0)
        .refreshable { await pull() }
        .accessibilityIdentifier("changes-list")
    }

    /// A pull reads the list again; if that fails, the list stays as it was and a notice says so until dismissed or
    /// until a read works. Reads the sheet makes by itself (a count that changed, the computer back online) stay
    /// silent.
    private func pull() async {
        let failure = await model.load()
        refreshFailure = failure
        if let failure { AccessibilityNotification.Announcement("Couldn't refresh. \(failure)").post() }
    }

    /// Where the sections' heads sit: just inside the cards' edge.
    private static let headInsets = EdgeInsets(top: 0, leading: 4, bottom: 8, trailing: 4)

    /// One repository's files, a tap opening each; `first` is how many rows come before, for the rise.
    private func rows(_ group: RepoGroup, from first: Int) -> some View {
        ForEach(Array(group.files.enumerated()), id: \.element.id) { index, file in
            Button {
                path.append(.file(file.key))
            } label: {
                ChangedFileRow(file: file, session: shown.id)
                    // One level in: a list cell's outermost modifiers don't animate.
                    .sheetCascade(step: 1 + first + index)
            }
            .buttonStyle(RowButtonStyle())
            .listRowInsets(EdgeInsets())
            .listRowBackground(Aurora.bg2)
            .listRowSeparatorTint(Aurora.line)
            // Combined, so the row keeps its button's action; read as one sentence.
            .accessibilityElement(children: .combine)
            .accessibilityLabel(ChangeWords.spoken(file))
            .accessibilityHint("Shows its changed lines")
            .accessibilityIdentifier("changes-file-\(file.key)")
        }
    }

    // MARK: Header

    /// The scope as a pull-down, then the branch, "Not committed" and the shown files' totals.
    private func header(_ files: [ChangedFile], in list: ChangeList) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            scopeMenu
            if !files.isEmpty { summary(files, in: list) }
        }
        .padding(.top, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var scopeTitle: String {
        model.choices.first { $0.scope == model.scope }?.title ?? ChangeScopes.sessionTitle
    }

    /// The choice of scope, narrowest first; a switch is instant (the list is already here), and plays no move under
    /// Reduce Motion.
    private var scopeMenu: some View {
        let scope = Binding(get: { model.scope }, set: { chosen in
            withAnimation(reduced ? nil : Aurora.medium) { model.scope = chosen }
        })
        return Menu {
            Picker(selection: scope) {
                ForEach(model.choices) { choice in
                    Text(choice.title).tag(choice.scope)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(scopeTitle)
                    .font(AuroraFont.ui(22, .semibold, relativeTo: .title2))
                    .foregroundStyle(Aurora.text)
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Aurora.violetLight)
            }
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        // Made again for each theme: a menu picker keeps the accent it was made with.
        .id(LiveLook.shared.look.themeID)
        .accessibilityLabel("Scope")
        .accessibilityValue(scopeTitle)
        .accessibilityHint("Chooses whose changes show")
        .accessibilityIdentifier("changes-scope")
    }

    /// The branch (or how many repositories), "Not committed", and the shown files' lines; at the largest text sizes
    /// one under the other.
    private func summary(_ files: [ChangedFile], in list: ChangeList) -> some View {
        let repos = Self.groups(files, in: list).compactMap(\.repo)
        let added = files.reduce(0) { $0 + ($1.added ?? 0) }
        let removed = files.reduce(0) { $0 + ($1.removed ?? 0) }
        let totals = LineCounts(added: added, removed: removed)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ChangeWords.lines(added: added, removed: removed) ?? "No lines counted")
            .accessibilityIdentifier("changes-totals")
        let chip = BranchChip(repos: repos)
        let state = Text("Not committed")
            .font(AuroraFont.ui(13.5, relativeTo: .footnote))
            .foregroundStyle(Aurora.text3)
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    chip
                    state
                    totals
                }
            } else {
                HStack(spacing: 10) {
                    chip
                    state
                    Spacer(minLength: 8)
                    totals
                }
            }
        }
    }

    // MARK: Grouping

    /// The shown files of one repository, in the list's order.
    struct RepoGroup: Identifiable {
        var repo: ChangeRepo?
        var files: [ChangedFile]
        var id: String { repo?.id ?? files.first?.repo ?? "" }
    }

    /// The files by repository, the repositories in the order their first file comes.
    static func groups(_ files: [ChangedFile], in list: ChangeList) -> [RepoGroup] {
        var groups: [RepoGroup] = []
        for file in files {
            if let index = groups.firstIndex(where: { $0.id == file.repo }) {
                groups[index].files.append(file)
            } else {
                groups.append(RepoGroup(repo: list.repo(of: file), files: [file]))
            }
        }
        return groups
    }

    /// How many rows come before `section`'s first one, for the rows' rise.
    private static func offset(of section: Int, in groups: [RepoGroup]) -> Int {
        groups.prefix(section).reduce(0) { $0 + $1.files.count }
    }

    /// How many of the files the computer left out this scope may be missing: all of them for the whole project and a
    /// workspace (which keeps hand edits). A session's or an activity's files are among those some session changed,
    /// which the computer lists first: none of them was left out unless the list ends on one.
    static func leftOut(_ list: ChangeList, scope: ChangeScope) -> Int {
        switch scope {
        case .project, .workspace: list.more
        case .session, .activity: list.files.last?.by.isEmpty == false ? list.more : 0
        }
    }
}

/// Where the shown files are: the branch of their repository, or how many repositories when there are several.
private struct BranchChip: View {
    let repos: [ChangeRepo]

    var body: some View {
        let one = repos.count == 1 ? repos.first : nil
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(one?.worktree == true ? Aurora.worktree : Aurora.text3)
            Text(verbatim: one.map { $0.branch ?? $0.name } ?? "\(repos.count) repositories")
                .font(AuroraFont.mono(12, relativeTo: .caption))
                .foregroundStyle(Aurora.text2)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(Aurora.bg2))
        .overlay(Capsule().strokeBorder(Aurora.line, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(one))
        .accessibilityIdentifier("changes-branch")
    }

    private func spoken(_ one: ChangeRepo?) -> String {
        guard let one else { return "\(repos.count) repositories" }
        if let branch = one.branch { return "Branch \(branch)" }
        return "Repository \(one.name)"
    }
}

/// A notice (or anything short) in the middle of the room it has, scrolling when it is taller (the largest text
/// sizes), and read again on a pull.
struct CenteredScroll<Content: View>: View {
    let refresh: () async -> Void
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .refreshable { await refresh() }
        }
    }
}
