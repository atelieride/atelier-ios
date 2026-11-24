import AtelierCore
import SwiftUI

/// Where a new session should start: chosen in the sheet, or given by the "+" that opened it.
struct NewSessionTarget: Hashable {
    var project: String?
    /// A workspace or activity of the project's layout.
    var place: String?
    /// What the menu item chose: a Claude session or a terminal.
    var kind: SessionKind = .claude
}

/// "+": project, then workspace or activity, then Claude session or Terminal, then account; started exactly as
/// Atelier's own New Session would there.
struct NewSessionSheet: View {
    let connection: ComputerConnection
    let target: NewSessionTarget
    let onCreated: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind = SessionKind.claude
    @State private var project: String?
    @State private var place: String?
    @State private var account: String?
    @State private var creating = false
    @State private var error: String?

    init(connection: ComputerConnection, target: NewSessionTarget, onCreated: @escaping (String) -> Void) {
        self.connection = connection
        self.target = target
        self.onCreated = onCreated
        _kind = State(initialValue: target.kind)
    }

    /// Projects with an open window first, in the host's order otherwise.
    private var projects: [Project] {
        connection.projects.filter(\.open) + connection.projects.filter { !$0.open }
    }

    private var workspaces: AtelierCore.Layout.Workspaces? {
        guard let project, let workspaces = connection.layouts[project]?.workspaces,
              workspaces.places.contains(where: { $0.parent == nil }) else { return nil }
        return workspaces
    }

    /// Workspaces in sidebar order, each followed by its activities when Atelier shows them.
    private var places: [PlaceChoice] {
        guard let project, workspaces != nil else { return [] }
        return connection.layouts[project]?.placeChoices ?? []
    }

    private var accounts: [Account] { connection.accounts }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    section("Project") {
                        ForEach(Array(projects.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Divider().overlay(Aurora.lineSoft).padding(.leading, 44) }
                            Choice(selected: project == item.id, id: "project-\(item.id)") {
                                choose(project: item.id)
                            } label: {
                                ProjectDot(color: item.color, size: 10)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(AuroraFont.ui(16, .medium, relativeTo: .body))
                                        .foregroundStyle(Aurora.text)
                                    if !item.open {
                                        Text("opens its window")
                                            .font(AuroraFont.ui(13, relativeTo: .caption))
                                            .foregroundStyle(Aurora.text4)
                                    }
                                }
                            }
                            .sheetCascade(step: index)
                        }
                    }
                    if !places.isEmpty {
                        section("Workspace") {
                            ForEach(Array(places.enumerated()), id: \.element.id) { index, entry in
                                if index > 0 { Divider().overlay(Aurora.lineSoft).padding(.leading, 44) }
                                Choice(selected: place == entry.place.id, id: "place-\(entry.place.id)") {
                                    withAnimation(Aurora.fast) { place = entry.place.id }
                                } label: {
                                    WorkspaceGlyph(color: Aurora.projectColor(entry.place.color),
                                                   size: entry.isActivity ? 16 : 19, outline: entry.isActivity)
                                        .frame(width: 18)
                                        .padding(.leading, entry.isActivity ? 16 : 0)
                                    Text(entry.place.name)
                                        .font(AuroraFont.ui(16, entry.isActivity ? .regular : .medium, relativeTo: .body))
                                        .foregroundStyle(Aurora.text)
                                    if entry.place.id == workspaces?.active {
                                        Text("in front")
                                            .font(AuroraFont.ui(12, relativeTo: .caption))
                                            .foregroundStyle(Aurora.text4)
                                    }
                                }
                                .sheetCascade(step: index)
                            }
                        }
                        .transition(.opacity)
                    }
                    if kind == .claude, accounts.count > 1 {
                        section("Account") {
                            ForEach(Array(accounts.enumerated()), id: \.element.id) { index, item in
                                if index > 0 { Divider().overlay(Aurora.lineSoft).padding(.leading, 44) }
                                Choice(selected: account == item.id, id: "account-\(item.id)") {
                                    withAnimation(Aurora.fast) { account = item.id }
                                } label: {
                                    Image(systemName: "person.crop.circle.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(Aurora.personColor(item.color))
                                        .frame(width: 18)
                                    Text(item.name)
                                        .font(AuroraFont.ui(16, .medium, relativeTo: .body))
                                        .foregroundStyle(Aurora.text)
                                    if item.isDefault {
                                        Text("default")
                                            .font(AuroraFont.ui(12, relativeTo: .caption))
                                            .foregroundStyle(Aurora.text4)
                                    }
                                }
                            }
                        }
                        .transition(.opacity)
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(AuroraFont.ui(15, relativeTo: .footnote))
                            .foregroundStyle(Aurora.textError)
                            .transition(.opacity)
                    }
                }
                .padding(16)
                .animation(Aurora.medium, value: kind)
                .animation(Aurora.medium, value: project)
            }
            // The kind stays in view while the lists scroll.
            .safeAreaInset(edge: .top, spacing: 0) {
                KindPicker(kind: $kind)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
                    .background(Aurora.bg1)
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: create) {
                    HStack(spacing: 10) {
                        if creating { BrandSpinner(size: 16, lineWidth: 2) }
                        Text(creating ? "Starting…" : (kind == .claude ? "Start Claude session" : "Open terminal"))
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(project == nil || creating || connection.status != .online)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Aurora.bg1.opacity(0.92))
                .accessibilityIdentifier("new-session-start")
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
        }
        .sheetDepth(detents: [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .onAppear {
            choose(project: target.project ?? projects.first?.id)
            if let wanted = target.place, places.contains(where: { $0.place.id == wanted }) { place = wanted }
            account = accounts.first(where: \.isDefault)?.id ?? accounts.first?.id
        }
        .sensoryFeedback(.selection, trigger: project)
        .sensoryFeedback(.selection, trigger: place)
        .sensoryFeedback(.selection, trigger: kind)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).sectionLabelStyle().padding(.leading, 4)
            VStack(spacing: 0, content: content)
                .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bg2))
                .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .strokeBorder(Aurora.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
        }
    }

    /// A project chosen: its place in front is where a new row would land in Atelier.
    private func choose(project id: String?) {
        withAnimation(Aurora.fast) {
            project = id
            place = workspaces.map { active in
                places.first { $0.place.id == active.active }?.place.id ?? places.first?.place.id
            } ?? nil
        }
    }

    private func create() {
        guard let project else { return }
        creating = true
        error = nil
        // The default account is what Atelier uses anyway: only another one is named.
        let chosenAccount = kind == .claude ? accounts.first { $0.id == account && !$0.isDefault }?.id : nil
        Task {
            do {
                let id = try await connection.create(project: project, kind: kind,
                                                     place: workspaces == nil ? nil : place, account: chosenAccount)
                onCreated(id)
            } catch RequestError.host(_, let message) {
                withAnimation { error = message.isEmpty ? "The computer couldn't start it." : message }
            } catch {
                withAnimation { self.error = "Couldn't reach the computer. Try again." }
            }
            creating = false
        }
    }
}

/// Claude session or Terminal, as a two-segment control.
private struct KindPicker: View {
    @Binding var kind: SessionKind
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 4) {
            segment(.claude, title: "Claude session", symbol: "sparkle")
            segment(.terminal, title: "Terminal", symbol: "terminal")
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: Aurora.radius + 2, style: .continuous).fill(Aurora.bg2))
        .overlay(RoundedRectangle(cornerRadius: Aurora.radius + 2, style: .continuous).strokeBorder(Aurora.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private func segment(_ value: SessionKind, title: String, symbol: String) -> some View {
        let selected = kind == value
        return Button {
            withAnimation(Aurora.medium) { kind = value }
        } label: {
            Label(title, systemImage: symbol)
                .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(selected ? .white : Aurora.text3)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
                            .fill(LinearGradient(colors: [Aurora.violet.opacity(0.55), Aurora.pink.opacity(0.38)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
                                .strokeBorder(Aurora.violetSoft.opacity(0.45), lineWidth: 1))
                            .shadow(color: Aurora.pink.opacity(0.35), radius: 8, y: 3)
                            .matchedGeometryEffect(id: "segment", in: namespace)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("kind-\(value.rawValue)")
    }
}

/// One choice in a list: a radio on the trailing side.
private struct Choice<Label: View>: View {
    let selected: Bool
    let id: String
    let choose: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                label
                Spacer()
                ZStack {
                    Circle().strokeBorder(selected ? Aurora.violet : Aurora.lineStrong, lineWidth: 1.5)
                        .frame(width: 22, height: 22)
                    if selected {
                        Circle().fill(Aurora.brand).frame(width: 12, height: 12)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
            .background(selected ? Aurora.violet.opacity(0.08) : .clear)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}
