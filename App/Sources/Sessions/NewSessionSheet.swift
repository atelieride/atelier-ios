import AtelierCore
import SwiftUI

/// "+": a project and Claude session or Terminal, started exactly as Atelier's own New Session would there.
struct NewSessionSheet: View {
    let connection: ComputerConnection
    let preselected: String?
    let onCreated: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind = SessionKind.claude
    @State private var project: String?
    @State private var creating = false
    @State private var error: String?

    /// Projects with an open window first, in the host's order otherwise.
    private var projects: [Project] {
        connection.projects.filter(\.open) + connection.projects.filter { !$0.open }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Project").sectionLabelStyle().padding(.leading, 4)
                        VStack(spacing: 0) {
                            ForEach(Array(projects.enumerated()), id: \.element.id) { index, item in
                                if index > 0 { Divider().overlay(Aurora.lineSoft).padding(.leading, 44) }
                                ProjectChoice(project: item, selected: project == item.id) {
                                    withAnimation(Aurora.fast) { project = item.id }
                                }
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bg2))
                        .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                            .strokeBorder(Aurora.line, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(AuroraFont.ui(15, relativeTo: .footnote))
                            .foregroundStyle(Aurora.textError)
                            .transition(.opacity)
                    }
                }
                .padding(16)
            }
            // The kind stays in view while the project list scrolls.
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
            .navigationTitle("New session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .toolbarBackground(Aurora.bg1, for: .navigationBar)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .onAppear { project = preselected ?? projects.first?.id }
        .sensoryFeedback(.selection, trigger: project)
        .sensoryFeedback(.selection, trigger: kind)
    }

    private func create() {
        guard let project else { return }
        creating = true
        error = nil
        Task {
            do {
                let id = try await connection.create(project: project, kind: kind)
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

/// Claude session or Terminal, as a two-segment control with arrow-key support.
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

private struct ProjectChoice: View {
    let project: Project
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                ProjectDot(color: project.color, size: 10)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .font(AuroraFont.ui(16, .medium, relativeTo: .body))
                        .foregroundStyle(Aurora.text)
                    if !project.open {
                        Text("window closed")
                            .font(AuroraFont.ui(13, relativeTo: .caption))
                            .foregroundStyle(Aurora.text4)
                    }
                }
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
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("project-\(project.id)")
    }
}
