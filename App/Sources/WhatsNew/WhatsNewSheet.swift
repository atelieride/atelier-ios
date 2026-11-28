import AtelierCore
import SwiftUI

/// The release notes the app ships: CHANGELOG.md in its bundle, read once.
enum ReleaseNotes {
    static let all: [WhatsNew.Release] = {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return WhatsNew.releases(in: text)
    }()
}

/// After an update, once: the builds since the one last opened, newest open, older ones folded; "Got it" closes it.
struct WhatsNewSheet: View {
    let presentation: WhatsNew.Presentation
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                WhatsNewHeader(build: presentation.releases.first?.build, updatedFrom: presentation.updatedFrom)
                WhatsNewNotes(releases: presentation.releases, hostVersion: model.selectedConnection?.hostVersion)
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        // On the notes alone: set below the inset, it would name "Got it" too.
        .accessibilityIdentifier("whats-new-sheet")
        .safeAreaInset(edge: .bottom) {
            Button("Got it") { dismiss() }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("whats-new-done")
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .background(Aurora.bg1)
        }
        .background(Aurora.bg1.ignoresSafeArea())
        .sheetDepth(detents: [.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
    }
}

/// Settings › About › What's New: the recent builds' notes.
struct WhatsNewPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let releases = WhatsNew.recent(ReleaseNotes.all, current: .max)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if releases.isEmpty {
                    Text("No notes for this build.")
                        .font(AuroraFont.ui(15, relativeTo: .body))
                        .foregroundStyle(Aurora.text3)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                } else {
                    WhatsNewNotes(releases: releases, hostVersion: model.selectedConnection?.hostVersion)
                }
            }
            .padding(16)
        }
        .background(Aurora.bg1.ignoresSafeArea())
        .navigationTitle("What's New")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("whats-new-page")
    }
}

/// The mark, the title, the build the phone was updated from, and the running build.
private struct WhatsNewHeader: View {
    let build: Int?
    let updatedFrom: Int?

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            BrandMark(size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text("What's new")
                    .font(AuroraFont.ui(24, .semibold, relativeTo: .title2))
                    .foregroundStyle(Aurora.text)
                    .accessibilityAddTraits(.isHeader)
                if let updatedFrom {
                    // Verbatim: a number in a localized string takes the locale's grouping ("1.240").
                    Text(verbatim: "Updated from build \(updatedFrom)")
                        .font(AuroraFont.ui(14, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.text3)
                        .accessibilityIdentifier("whats-new-from")
                }
            }
            Spacer(minLength: 8)
            if let build {
                Text(verbatim: "Build \(build)")
                    .font(AuroraFont.mono(13, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text2)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Aurora.bg3))
                    .overlay(Capsule().strokeBorder(Aurora.line, lineWidth: 1))
            }
        }
    }
}

/// Each build as a card: its head (a tap folds or opens it), then its changes. The newest starts open.
struct WhatsNewNotes: View {
    let releases: [WhatsNew.Release]
    /// The shown computer's Atelier version, nil until it has said it.
    let hostVersion: String?
    @State private var open: Set<Int>

    init(releases: [WhatsNew.Release], hostVersion: String?) {
        self.releases = releases
        self.hostVersion = hostVersion
        _open = State(initialValue: Set(releases.prefix(1).map(\.build)))
    }

    var body: some View {
        VStack(spacing: 12) {
            ForEach(Array(releases.enumerated()), id: \.element.id) { step, release in
                ReleaseCard(release: release, latest: step == 0, isOpen: open.contains(release.build),
                            hostVersion: hostVersion) {
                    withAnimation(Aurora.medium) {
                        if open.contains(release.build) { open.remove(release.build) } else { open.insert(release.build) }
                    }
                }
                .sheetCascade(step: step)
            }
        }
    }
}

private struct ReleaseCard: View {
    let release: WhatsNew.Release
    let latest: Bool
    let isOpen: Bool
    let hostVersion: String?
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Aurora.text3)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Text(verbatim: "Build \(release.build)")
                        .font(AuroraFont.mono(15, .semibold, relativeTo: .body))
                        .foregroundStyle(Aurora.text)
                    if latest {
                        Text("Latest")
                            .font(AuroraFont.ui(12, .semibold, relativeTo: .caption))
                            .foregroundStyle(Aurora.onBrand)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Aurora.brand))
                    }
                    Spacer(minLength: 8)
                    if !isOpen {
                        Text(verbatim: release.items.count == 1 ? "1 change" : "\(release.items.count) changes")
                            .font(AuroraFont.ui(13, relativeTo: .footnote))
                            .foregroundStyle(Aurora.text4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityValue(isOpen ? "Open" : "Folded")
            .accessibilityIdentifier("whats-new-build-\(release.build)")
            if isOpen {
                Rectangle().fill(Aurora.line).frame(height: 1)
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(release.items.enumerated()), id: \.offset) { _, item in
                        ChangeRow(item: item, hostVersion: hostVersion)
                    }
                }
                .padding(16)
                .transition(.opacity)
            }
        }
        .card(padding: 0)
        .clipShape(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
    }
}

/// One change: a dot, its text, and what the computer still needs for it.
private struct ChangeRow: View {
    let item: WhatsNew.Item
    let hostVersion: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(Aurora.brand)
                .frame(width: 6, height: 6)
                // On the first line's lowercase letters.
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(Self.text(item.text))
                    .font(AuroraFont.ui(15, relativeTo: .body))
                    .foregroundStyle(Aurora.text2)
                    .fixedSize(horizontal: false, vertical: true)
                needs
            }
        }
    }

    /// Nothing once the computer's Atelier has the change; amber while it is older; plain while it isn't known.
    @ViewBuilder
    private var needs: some View {
        if let needed = item.needsAtelierAfter {
            switch item.isMet(by: hostVersion) {
            case true?:
                EmptyView()
            case false?:
                Pill(tint: Aurora.waiting) {
                    Image(systemName: "arrow.up.circle")
                    Text("Update Atelier on the computer")
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Update Atelier on the computer")
                .accessibilityIdentifier("whats-new-update-atelier")
            case nil:
                Pill(tint: Aurora.text3) {
                    Image(systemName: "arrow.up.circle")
                    Text(verbatim: "Needs Atelier after \(needed)")
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Needs Atelier after \(needed)")
                .accessibilityIdentifier("whats-new-needs-atelier")
            }
        }
    }

    /// The bullet's `**bold**` and `` `code` `` drawn; anything else as plain text.
    private static func text(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var text = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
        for run in text.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            text[run.range].foregroundColor = Aurora.text
        }
        return text
    }
}

/// Shows "What's new" once after an update, when the list is in front with nothing over it: after the launch, past the
/// lock, never over onboarding, a sheet or a session. A launch that never gets there leaves it for the next.
struct WhatsNewAtLaunch: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(AppLock.self) private var lock
    @Environment(Router.self) private var router
    @Environment(LaunchCoordinator.self) private var launch: LaunchCoordinator?
    @Environment(\.scenePhase) private var scenePhase
    @State private var decided = false

    private var ready: Bool {
        !decided && (launch?.phase ?? .done) == .done && scenePhase == .active && !lock.isLocked
            && !router.showsOnboarding && !router.coversSessions && router.openSessionID == nil
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                // A first install has nothing it was updated from: its own build is the one seen.
                let seen = WhatsNewSeen(defaults: model.environment.defaults)
                if model.computers.isEmpty, seen.lastSeen == nil { seen.record() }
            }
            .task(id: ready) {
                guard ready else { return }
                // Once the list has settled; anything that comes over it meanwhile cancels this.
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, ready else { return }
                decided = true
                let seen = WhatsNewSeen(defaults: model.environment.defaults)
                let shown = WhatsNew.toShow(ReleaseNotes.all, lastSeen: seen.lastSeen, current: seen.current,
                                            paired: !model.computers.isEmpty)
                seen.record()
                if let shown { router.sheet = .whatsNew(shown) }
            }
    }
}

/// The build whose notes were last shown or skipped, in the app's settings.
struct WhatsNewSeen {
    static let key = "whatsNewLastSeenBuild"
    /// The build this launch counts as, in place of its own (Debug builds are build 1): `-WhatsNewBuild`.
    @MainActor static var buildOverride: Int?

    let defaults: UserDefaults

    var lastSeen: Int? { defaults.object(forKey: Self.key) as? Int }

    @MainActor var current: Int { Self.buildOverride ?? Int(DeviceInfo.build) ?? 0 }

    @MainActor func record() { defaults.set(current, forKey: Self.key) }
}
