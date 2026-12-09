import AtelierCore
import SwiftUI

// MARK: What a place shows

/// A place to start in as the New session sheet, its pills and its picker show it: its name, what holds it, its glyph
/// and its color.
struct PlaceFacts {
    enum Glyph { case workspace, activity, window }

    let ref: PlaceRef
    /// The workspace's or activity's name; the project's for a window without workspaces.
    let name: String
    /// What holds it: the project ("aurora-web") for a workspace, the project and workspace ("aurora-web › Sidebar
    /// v2") for an activity; nil for a window.
    let path: String?
    let glyph: Glyph
    /// The place's color (`Palette.place`), or the project's for a window.
    let color: Int?
    /// A window the computer doesn't have open: starting there opens it.
    let closed: Bool

    /// `ref` as resolved by `context` (`NewSessionContext.resolved`); nil when its project isn't listed.
    init?(_ ref: PlaceRef, in context: NewSessionContext) {
        guard let project = context.projects.first(where: { $0.id == ref.project }) else { return nil }
        self.ref = ref
        closed = !project.open
        let choices = context.layouts[project.id]?.placeChoices ?? []
        // A closed window is offered as itself, whatever its places: starting there opens it on its place in front.
        guard !closed, let id = ref.place, let choice = choices.first(where: { $0.id == id }) else {
            name = project.name
            path = nil
            glyph = .window
            color = project.color
            return
        }
        name = choice.place.name.isEmpty ? (choice.isActivity ? "Activity" : "Workspace") : choice.place.name
        glyph = choice.isActivity ? .activity : .workspace
        color = choice.place.color
        let workspace = choice.place.parent.flatMap { parent in choices.first { $0.id == parent }?.place.name }
        path = [project.name, workspace].compactMap { $0 }.joined(separator: " › ")
    }

    /// Its glyph's color: the place's own, a window's in its project's name tone (off the list a project is its name
    /// in its color, never a dot of it).
    var tint: Color {
        glyph == .window ? Aurora.projectName(color) : Aurora.projectColor(color)
    }
}

/// A place's glyph in its color: a workspace's stacked panes, an activity's outline, a window for a project without
/// workspaces.
struct PlaceGlyph: View {
    let facts: PlaceFacts
    var size: CGFloat = 19

    var body: some View {
        Group {
            switch facts.glyph {
            case .workspace:
                WorkspaceGlyph(color: facts.tint, size: size)
            case .activity:
                WorkspaceGlyph(color: facts.tint, size: size - 3, outline: true)
            case .window:
                Image(systemName: "macwindow")
                    .font(.system(size: size * 0.8, weight: .medium))
                    .foregroundStyle(facts.tint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The sheet's rounded square behind a glyph, a soft fill of its color.
struct ChoiceTile<Glyph: View>: View {
    let color: Color
    @ViewBuilder let glyph: Glyph

    var body: some View {
        RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
            .fill(color.opacity(0.16))
            .frame(width: 38, height: 38)
            .overlay { glyph }
            .accessibilityHidden(true)
    }
}

/// An account's glyph on its tile, in its color.
struct AccountGlyph: View {
    let account: Account

    var body: some View {
        let color = Aurora.personColor(account.color)
        ChoiceTile(color: color) {
            Image(systemName: "person.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
        }
    }
}

/// An account's 5-hour use: a small bar and its percentage, in the usage tone (amber from 80%, rose from 95%).
struct FiveHourMeter: View {
    let window: Account.Window
    var width: CGFloat = 40

    var body: some View {
        let pct = window.pct
        let tone = Aurora.usageTone(pct)
        HStack(spacing: 6) {
            ZStack(alignment: .leading) {
                Capsule().fill(Aurora.bg3)
                Capsule().fill(tone).frame(width: max(width * min(pct, 100) / 100, 4))
            }
            .frame(width: width, height: 5)
            Text("\(Int(pct.rounded()))%")
                .font(AuroraFont.mono(12, .medium, relativeTo: .caption))
                .foregroundStyle(pct >= 80 ? tone : Aurora.text2)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(pct))
    }

    static func spoken(_ pct: Double) -> String { "5-hour use \(Int(pct.rounded())) percent" }
}

extension Account {
    /// Its 5-hour window while it still runs at `now` (ms); nil once it has reset or was never known.
    func liveFiveHour(now: Double) -> Window? {
        fiveHour.flatMap { $0.resetsAt > now ? $0 : nil }
    }
}

// MARK: The place picker

/// Where a new session starts, pushed inside the New session sheet: the open windows in the computer's order, a
/// project with workspaces under its name (its workspaces, their activities stepped in), one without as a row of its
/// own; then the closed ones, which open their window. Each row names the account its sessions share when that isn't
/// the default one; the current place has a check. A tap chooses and goes back.
struct PlacePicker: View {
    let context: NewSessionContext
    let current: PlaceRef?
    /// Where the person was last (`NewSessionContext.suggestedPlace`, `.lastUsed`).
    let last: PlaceRef?
    let choose: (PlaceRef) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Group: Identifiable {
        /// An open window with workspaces, under its name.
        case places(Project, [PlaceChoice])
        /// Open windows without workspaces, one row each.
        case windows([Project])
        /// "Other windows": the closed ones.
        case closed([Project])

        var id: String {
            switch self {
            case .places(let project, _): "places-\(project.id)"
            case .windows(let projects): "windows-\(projects.first?.id ?? "")"
            case .closed: "closed"
            }
        }
    }

    private var groups: [Group] {
        var groups: [Group] = []
        for project in context.projects where project.open {
            let choices = context.layouts[project.id]?.placeChoices ?? []
            if !choices.isEmpty {
                groups.append(.places(project, choices))
            } else if case .windows(let projects)? = groups.last {
                // Neighbours without workspaces share a card.
                groups[groups.count - 1] = .windows(projects + [project])
            } else {
                groups.append(.windows([project]))
            }
        }
        let closed = context.projects.filter { !$0.open }
        if !closed.isEmpty { groups.append(.closed(closed)) }
        return groups
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(groups) { group in
                    switch group {
                    case .places(let project, let choices):
                        section(project.name, tint: Aurora.projectName(project.color)) {
                            ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                                if index > 0 { divider(indent: choice.isActivity ? 62 : 44) }
                                row(PlaceRef(project: project.id, place: choice.id), indent: choice.isActivity)
                            }
                        }
                    case .windows(let projects):
                        section(nil) { windowRows(projects) }
                    case .closed(let projects):
                        section("Other windows", tint: Aurora.text3) { windowRows(projects) }
                    }
                }
            }
            .padding(16)
        }
        .background(Aurora.bg1.ignoresSafeArea())
        .navigationTitle("Start in")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Aurora.bg1, for: .navigationBar)
    }

    @ViewBuilder
    private func windowRows(_ projects: [Project]) -> some View {
        ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
            if index > 0 { divider(indent: 44) }
            row(PlaceRef(project: project.id), indent: false)
        }
    }

    private func section(_ title: String?, tint: Color = Aurora.text3,
                         @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(AuroraFont.ui(13, .semibold, relativeTo: .footnote))
                    .foregroundStyle(tint)
                    .padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0, content: content)
                .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bg2))
                .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .strokeBorder(Aurora.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
        }
    }

    private func divider(indent: CGFloat) -> some View {
        Divider().overlay(Aurora.lineSoft).padding(.leading, indent)
    }

    /// What a row says under its name: a closed window opens; a place is in front, or where the person was last.
    private func notes(_ ref: PlaceRef, facts: PlaceFacts) -> [String] {
        if facts.closed { return ["opens its window"] }
        var notes: [String] = []
        if facts.glyph != .window, context.resolved(PlaceRef(project: ref.project)) == ref { notes.append("in front") }
        if ref == last { notes.append("where you were last") }
        return notes
    }

    @ViewBuilder
    private func row(_ ref: PlaceRef, indent: Bool) -> some View {
        if let facts = PlaceFacts(ref, in: context) {
            let resolved = context.resolved(ref) ?? ref
            let selected = resolved == current
            let notes = notes(ref, facts: facts)
            // Named when most of its sessions use another account than the default.
            let shared = context.suggestedAccount(for: resolved).flatMap { $0.reason == .sharedHere ? $0.account : nil }
            Button { choose(resolved) } label: {
                HStack(spacing: 12) {
                    PlaceGlyph(facts: facts, size: indent ? 18 : 19)
                        .padding(.leading, indent ? 18 : 0)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(facts.name)
                            .font(AuroraFont.ui(16, facts.glyph == .window ? .semibold : indent ? .regular : .medium,
                                                relativeTo: .body))
                            .foregroundStyle(facts.glyph == .window ? Aurora.projectName(facts.color) : Aurora.text)
                        if !notes.isEmpty {
                            Text(notes.joined(separator: " · "))
                                .font(AuroraFont.ui(13, relativeTo: .footnote))
                                .foregroundStyle(Aurora.text3)
                        }
                        // At the largest text sizes the account goes under the name, which keeps the width.
                        if let shared, typeSize.isAccessibilitySize { AccountChip(account: shared).padding(.top, 4) }
                    }
                    Spacer(minLength: 6)
                    if let shared, !typeSize.isAccessibilitySize { AccountChip(account: shared) }
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Aurora.violetLight)
                        .opacity(selected ? 1 : 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
                .background(selected ? Aurora.violet.opacity(0.08) : .clear)
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(([spokenName(facts)] + notes + [shared.map { "account \($0.name)" }].compactMap { $0 })
                .joined(separator: ", "))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier(facts.glyph == .window ? "project-\(ref.project)" : "place-\(ref.place ?? "")")
        }
    }

    private func spokenName(_ facts: PlaceFacts) -> String {
        switch facts.glyph {
        case .workspace: "Workspace \(facts.name)"
        case .activity: "Activity \(facts.name)"
        case .window: facts.name
        }
    }
}

// MARK: The account picker

/// Which account a new Claude session runs as, pushed inside the New session sheet: each with its color, its name,
/// the default one tagged, its 5-hour use and when that resets; the current one has a check. A tap chooses and goes
/// back.
struct AccountPicker: View {
    let accounts: [Account]
    let current: String?
    let choose: (Account) -> Void

    var body: some View {
        // The times to reset count in minutes.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date.timeIntervalSince1970 * 1000
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                        if index > 0 { Divider().overlay(Aurora.lineSoft).padding(.leading, 64) }
                        row(account, now: now)
                    }
                }
                .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bg2))
                .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .strokeBorder(Aurora.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
                .padding(16)
            }
        }
        .background(Aurora.bg1.ignoresSafeArea())
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Aurora.bg1, for: .navigationBar)
    }

    private func row(_ account: Account, now: Double) -> some View {
        let selected = account.id == current
        let window = account.liveFiveHour(now: now)
        return Button { choose(account) } label: {
            HStack(spacing: 12) {
                AccountGlyph(account: account)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(account.name)
                            .font(AuroraFont.ui(16, .semibold, relativeTo: .body))
                            .foregroundStyle(Aurora.text)
                        if account.isDefault {
                            Text("default")
                                .font(AuroraFont.ui(13, relativeTo: .footnote))
                                .foregroundStyle(Aurora.text4)
                        }
                    }
                    if let window {
                        HStack(spacing: 7) {
                            Text("5h")
                                .font(AuroraFont.ui(12, .semibold, relativeTo: .caption))
                                .foregroundStyle(Aurora.text4)
                            FiveHourMeter(window: window, width: 64)
                            Text(UsageFormat.untilReset(window.resetsAt, now: now))
                                .font(AuroraFont.mono(12, relativeTo: .caption))
                                .foregroundStyle(Aurora.text4)
                                .fixedSize()
                        }
                    }
                }
                Spacer(minLength: 6)
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Aurora.violetLight)
                    .opacity(selected ? 1 : 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
            .background(selected ? Aurora.violet.opacity(0.08) : .clear)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(([account.name, account.isDefault ? "default" : nil,
                              window.map { FiveHourMeter.spoken($0.pct) },
                              window.map { "resets in \(UsageFormat.untilReset($0.resetsAt, now: now, spoken: true))" }]
            .compactMap { $0 }).joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("account-\(account.id)")
    }
}
