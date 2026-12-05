import AtelierCore
import SwiftUI

// Workspaces and activities from the phone: naming a new one or renaming one, and moving a row into one. Each change
// is made on the computer, in the project's window, and shows in the project's next layout.

// MARK: Naming

/// A new workspace or activity to name, or one to rename.
struct PlaceNaming: Identifiable {
    enum Purpose {
        case newWorkspace
        case newActivity(workspace: AtelierCore.Layout.Place)
        case rename(AtelierCore.Layout.Place)
    }

    let id = UUID()
    let project: Project
    let purpose: Purpose
}

/// A small sheet with one field: the name, optional for a new place (Atelier's default shows as the placeholder),
/// required for a rename. The glyph shows the place's color: for a new one, the color Atelier will give it.
struct PlaceNameSheet: View {
    let naming: PlaceNaming
    let layout: AtelierCore.Layout?
    let computer: String
    /// Sends the name; the sheet waits for the answer, then closes.
    let commit: (String) async throws -> Void
    /// After the sheet closed on a failure: the list says what went wrong.
    let failed: (any Error) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var sending = false
    @FocusState private var focused: Bool

    init(naming: PlaceNaming, layout: AtelierCore.Layout?, computer: String,
         commit: @escaping (String) async throws -> Void, failed: @escaping (any Error) -> Void) {
        self.naming = naming
        self.layout = layout
        self.computer = computer
        self.commit = commit
        self.failed = failed
        if case .rename(let place) = naming.purpose {
            _name = State(initialValue: place.name)
        } else {
            _name = State(initialValue: "")
        }
    }

    private var isActivity: Bool {
        switch naming.purpose {
        case .newWorkspace: false
        case .newActivity: true
        case .rename(let place): place.parent != nil
        }
    }

    private var isRename: Bool {
        if case .rename = naming.purpose { true } else { false }
    }

    private var title: String {
        switch naming.purpose {
        case .newWorkspace: "New workspace"
        case .newActivity: "New activity"
        case .rename(let place): place.parent == nil ? "Rename workspace" : "Rename activity"
        }
    }

    private var placeholder: String {
        switch naming.purpose {
        case .newWorkspace: NewPlace.workspaceName(after: layout)
        case .newActivity: NewPlace.activityName
        case .rename(let place): place.name.isEmpty ? "Name" : place.name
        }
    }

    private var color: Int {
        switch naming.purpose {
        case .newWorkspace:
            return NewPlace.workspaceColor(after: layout)
        case .newActivity(let workspace):
            return NewPlace.activityColor(in: workspace, places: layout?.workspaces?.places ?? [workspace])
        case .rename(let place):
            return place.color ?? 0
        }
    }

    /// The workspace an activity is in, for the line under the title.
    private var parent: AtelierCore.Layout.Place? {
        switch naming.purpose {
        case .newWorkspace: return nil
        case .newActivity(let workspace): return workspace
        case .rename(let place):
            return place.parent.flatMap { id in layout?.workspaces?.places.first { $0.id == id } }
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A rename needs a name; a new place takes Atelier's default without one.
    private var canSend: Bool { !sending && (!isRename || !trimmed.isEmpty) }

    /// What else happens on the computer (it never turns a feature on for this device).
    private var notes: [String] {
        naming.project.open ? [] : ["Its window opens on \(computer)."]
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                whereLine.sheetCascade(step: 0)
                field.sheetCascade(step: 1)
                ForEach(Array(notes.enumerated()), id: \.element) { index, note in
                    Label(note, systemImage: "info.circle")
                        .font(AuroraFont.ui(13.5, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text3)
                        .fixedSize(horizontal: false, vertical: true)
                        // One element that reads the note (not the icon's "Info").
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(note)
                        .accessibilityIdentifier("place-name-note")
                        .sheetCascade(step: index + 2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .safeAreaInset(edge: .bottom) {
                Button(action: send) {
                    HStack(spacing: 10) {
                        if sending { BrandSpinner(size: 16, lineWidth: 2) }
                        Text(sending ? (isRename ? "Renaming…" : "Creating…")
                             : isRename ? "Rename" : isActivity ? "Create activity" : "Create workspace")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!canSend)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .accessibilityIdentifier("place-name-confirm")
            }
            .background(Aurora.bg1.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("place-name-cancel")
                }
            }
            .toolbarBackground(Aurora.bg1, for: .navigationBar)
        }
        .sheetDepth(detents: [.height(notes.isEmpty ? 268 : 268 + 44 * CGFloat(notes.count))])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .interactiveDismissDisabled(sending)
        .onAppear { focused = true }
    }

    /// "In aurora-web", or "In Sidebar v2 · aurora-web" for an activity.
    private var whereLine: some View {
        HStack(spacing: 7) {
            Text("In").foregroundStyle(Aurora.text4)
            if let parent {
                WorkspaceGlyph(color: Aurora.projectColor(parent.color), size: 15)
                Text(parent.name).foregroundStyle(Aurora.text2)
                Text("·").foregroundStyle(Aurora.text4)
            }
            Text(naming.project.name)
                .foregroundStyle(Aurora.projectName(naming.project.color,
                                                    else: parent == nil ? Aurora.text2 : Aurora.text3))
        }
        .font(AuroraFont.ui(14, .medium, relativeTo: .subheadline))
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private var field: some View {
        HStack(spacing: 12) {
            WorkspaceGlyph(color: Aurora.projectColor(color), size: 22, outline: isActivity)
            TextField(placeholder, text: $name)
                .font(AuroraFont.ui(17, .medium, relativeTo: .body))
                .foregroundStyle(Aurora.text)
                .tint(Aurora.violetSoft)
                .focused($focused)
                .submitLabel(isRename ? .done : .go)
                .onSubmit(send)
                .textInputAutocapitalization(.sentences)
                .autocorrectionDisabled()
                .onChange(of: name) {
                    // Atelier takes 60 characters at most.
                    if name.utf16.count > DeviceMessage.nameLimit { name = String(name.prefix(DeviceMessage.nameLimit)) }
                }
                .accessibilityIdentifier("place-name-field")
            if !name.isEmpty {
                Button { name = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Aurora.text4)
                }
                .buttonStyle(HeadButtonStyle())
                .accessibilityLabel("Clear the name")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 54)
        .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bg2))
        .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
            .strokeBorder(focused ? Aurora.violetSoft.opacity(0.55) : Aurora.line, lineWidth: 1))
        .shadow(color: focused ? Aurora.violet.opacity(0.18) : .clear, radius: 10)
        .animation(Aurora.fast, value: focused)
    }

    private func send() {
        guard canSend else { return }
        if isRename, case .rename(let place) = naming.purpose, trimmed == place.name {
            dismiss()
            return
        }
        sending = true
        let name = trimmed
        Task {
            do {
                try await commit(name)
                dismiss()
            } catch {
                dismiss()
                failed(error)
            }
        }
    }
}

// MARK: Moving

/// A session, terminal or resumable to move into another place of its project.
struct MoveRequest: Identifiable {
    enum Kind { case claude, terminal, resumable }

    let id: String
    let title: String
    let kind: Kind
    let color: String?
    let project: Project
}

/// The project's workspaces and activities, as its sidebar lists them, the row's own marked: a tap moves it there.
struct MoveSheet: View {
    let request: MoveRequest
    let choices: [PlaceChoice]
    /// The place the row is in now.
    let current: String?
    let active: String?
    let move: (PlaceChoice) async throws -> Void
    let failed: (any Error) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sending: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    item.sheetCascade(step: 0)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Workspaces and activities").sectionLabelStyle().padding(.leading, 4)
                        VStack(spacing: 0) {
                            ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                                if index > 0 {
                                    Divider().overlay(Aurora.lineSoft).padding(.leading, choice.isActivity ? 62 : 44)
                                }
                                row(choice).sheetCascade(step: index)
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                            .fill(Aurora.bg2))
                        .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                            .strokeBorder(Aurora.line, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
                    }
                }
                .padding(16)
            }
            .background(Aurora.bg1.ignoresSafeArea())
            .navigationTitle("Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("move-cancel")
                }
            }
            .toolbarBackground(Aurora.bg1, for: .navigationBar)
        }
        .sheetDepth(detents: choices.count > 5 ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .interactiveDismissDisabled(sending != nil)
        .sensoryFeedback(.selection, trigger: sending)
    }

    /// What moves: its avatar or tile and its name.
    private var item: some View {
        HStack(spacing: 12) {
            switch request.kind {
            case .claude:
                SessionAvatar(title: request.title, color: Aurora.sessionColor(request.color), size: 32)
            case .resumable:
                SessionAvatar(title: request.title, color: Aurora.sessionColor(request.color), dim: true, size: 32)
            case .terminal:
                TerminalTile(size: 32)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(request.title)
                    .font(AuroraFont.ui(16, .semibold, relativeTo: .body))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                Text(request.project.name)
                    .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(Aurora.projectName(request.project.color, else: Aurora.text4))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    private func row(_ choice: PlaceChoice) -> some View {
        let isCurrent = choice.id == current
        return Button { send(choice) } label: {
            HStack(spacing: 12) {
                WorkspaceGlyph(color: Aurora.projectColor(choice.place.color), size: choice.isActivity ? 16 : 19,
                               outline: choice.isActivity)
                    .frame(width: 18)
                    .padding(.leading, choice.isActivity ? 18 : 0)
                Text(choice.place.name.isEmpty ? (choice.isActivity ? "Activity" : "Workspace") : choice.place.name)
                    .font(AuroraFont.ui(16, choice.isActivity ? .regular : .medium, relativeTo: .body))
                    .foregroundStyle(isCurrent ? Aurora.text3 : Aurora.text)
                    .lineLimit(1)
                if let folder = choice.place.folder {
                    Chip(tint: Aurora.text4) {
                        Image(systemName: "folder").font(.system(size: 9, weight: .semibold))
                        Text(folder)
                    }
                    .layoutPriority(-1)
                }
                if choice.id == active, !isCurrent {
                    Text("in front")
                        .font(AuroraFont.ui(12, relativeTo: .caption))
                        .foregroundStyle(Aurora.text4)
                }
                Spacer(minLength: 4)
                if sending == choice.id {
                    BrandSpinner(size: 18, lineWidth: 2)
                } else if isCurrent {
                    Label("Here now", systemImage: "checkmark")
                        .font(AuroraFont.ui(13, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Aurora.violetLight)
                        .labelStyle(TrailingIconLabelStyle())
                } else {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Aurora.text4)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
            .background(isCurrent ? Aurora.violet.opacity(0.08) : .clear)
        }
        .buttonStyle(RowButtonStyle())
        .disabled(isCurrent || sending != nil)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(choice.isActivity ? "Activity" : "Workspace") \(choice.place.name)")
        .accessibilityValue(isCurrent ? "here now" : "")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier("move-to-\(choice.id)")
    }

    private func send(_ choice: PlaceChoice) {
        guard sending == nil, choice.id != current else { return }
        sending = choice.id
        Task {
            do {
                try await move(choice)
                dismiss()
            } catch {
                dismiss()
                failed(error)
            }
        }
    }
}

/// The title, then the icon.
private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.title
            configuration.icon
        }
    }
}

// MARK: The "+" menus

/// "+" on a head: a tap opens the New session sheet for its place (`primary`); held, a menu of the rest (`items`), which
/// start at once. While a session it started is being created (`busy`) it spins, and a tap does nothing more.
struct PlusMenu<Items: View>: View {
    let label: String
    let id: String
    var size: CGFloat = 32
    var busy = false
    let primary: () -> Void
    @ViewBuilder let items: Items
    @Environment(SparkCoordinator.self) private var spark: SparkCoordinator?

    var body: some View {
        Menu {
            items
        } label: {
            ZStack {
                if busy {
                    BrandSpinner(size: size * 0.45, lineWidth: 2)
                        .transition(.opacity)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Aurora.text3)
                        .transition(.opacity)
                }
            }
            .frame(width: size, height: size)
            .background(Circle().fill(Aurora.bg3.opacity(0.8)))
            .overlay(Circle().strokeBorder(Aurora.line, lineWidth: 1))
            .contentShape(Circle())
            .background {
                // While its session starts, it says where it is: the dot sets off from it even when a tap was too
                // short for the pressed style to note it, or the list moved meanwhile.
                if busy {
                    Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        spark?.origin(id, frame: frame)
                    }
                }
            }
            .animation(Aurora.fast, value: busy)
        } primaryAction: {
            guard !busy else { return }
            primary()
        }
        .menuStyle(.button)
        // The items stay in the order written, whichever way the menu opens.
        .menuOrder(.fixed)
        // Dims while pressed, as the heads do; pressed (held for its menu), it notes where a new session's dot sets off.
        .buttonStyle(PlusButtonStyle(id: id))
        .accessibilityLabel(label)
        .accessibilityValue(busy ? "Starting" : "")
        .accessibilityHint("Hold for more choices")
        .accessibilityIdentifier(id)
    }
}

/// The accounts a head's "+" offers: the one a tap starts with (named only when there is a choice) and the others.
struct StartAccounts {
    var automatic: Account?
    var others: [Account] = []
}

/// What a head's "+" held and the head's context menu offer, in this order: a Claude session there at once (the
/// account it uses under it, when there is a choice), the same on each other account, a terminal, the New session
/// sheet for that place (the context menu only: a tap on the "+" opens it), then a new place in it.
struct NewItems: View {
    let startSession: () -> Void
    /// The account `startSession` uses, named when there are others.
    var account: Account? = nil
    var otherAccounts: [Account] = []
    let startAs: (Account) -> Void
    let newTerminal: () -> Void
    /// nil: not offered.
    let moreOptions: (() -> Void)?
    /// "New Workspace…" (a project) or "New Activity…" (a workspace); none for an activity.
    var newPlace: (title: String, symbol: String, action: () -> Void)? = nil

    var body: some View {
        Button(action: startSession) {
            Label("New Session", systemImage: "sparkle")
            if let account { Text(account.name) }
        }
        ForEach(otherAccounts) { other in
            Button("New Session as \(other.name)", systemImage: "person.crop.circle") { startAs(other) }
        }
        Button("New Terminal", systemImage: "terminal", action: newTerminal)
        if let moreOptions {
            Button("More Options…", systemImage: "slider.horizontal.3", action: moreOptions)
        }
        if let newPlace {
            Divider()
            Button(newPlace.title, systemImage: newPlace.symbol, action: newPlace.action)
        }
    }
}
