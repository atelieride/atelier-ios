import AtelierCore
import SwiftUI

/// What runs in one session's background, item by item, and its wake-ups, as Atelier's Background popover lists them:
/// what each one is, how it runs and for how long. It follows the computer while it is up; `shown` stands in once the
/// computer no longer lists the session.
struct BackgroundSheet: View {
    let connection: ComputerConnection
    let shown: Session
    @Environment(\.dismiss) private var dismiss

    private var session: Session { connection.sessions.first { $0.id == shown.id } ?? shown }

    var body: some View {
        let session = session
        NavigationStack {
            // Every second: an item's seconds ("42 s") and a wake-up's countdown move while the sheet is up.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let groups = BackgroundLook.groups(session.background ?? BackgroundList(), now: context.date)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if groups.isEmpty {
                            Text("Nothing runs in the background now.")
                                .font(AuroraFont.ui(15, relativeTo: .body))
                                .foregroundStyle(Aurora.text3)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 24)
                                .accessibilityIdentifier("background-empty")
                        }
                        ForEach(Array(groups.enumerated()), id: \.element.id) { step, group in
                            BackgroundGroupView(group: group)
                                .sheetCascade(step: step)
                        }
                        Text("As Atelier last saw them on your computer.")
                            .font(AuroraFont.ui(13, relativeTo: .footnote))
                            .foregroundStyle(Aurora.text4)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 2)
                    }
                    .padding(16)
                }
            }
            .background(Aurora.bg1.ignoresSafeArea())
            .navigationTitle("Background")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("background-done")
                }
            }
            .toolbarBackground(Aurora.bg1, for: .navigationBar)
        }
        .sheetDepth(detents: [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .accessibilityIdentifier("background-sheet")
    }
}

/// One section: its label, then its rows in a card.
private struct BackgroundGroupView: View {
    let group: BackgroundLook.Group

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.section.title)
                .sectionLabelStyle()
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Rectangle().fill(Aurora.line).frame(height: 1)
                            .padding(.leading, row.nested ? 58 : 40)
                    }
                    BackgroundRowView(row: row)
                }
            }
            .card(padding: 0)
        }
    }
}

/// An item: its glyph (with the working dot while it counts), what it is, its command, how it runs, for how long.
private struct BackgroundRowView: View {
    let row: BackgroundLook.Row

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: Self.symbol(row.glyph))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(row.live ? Aurora.working : Aurora.text3)
                    .frame(width: 20, height: 20)
                if row.live {
                    Circle().fill(Aurora.working).frame(width: 6, height: 6)
                        .overlay(Circle().stroke(Aurora.bg2, lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                }
            }
            .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.label)
                    .font(AuroraFont.ui(15, .medium, relativeTo: .body))
                    .foregroundStyle(row.live || row.glyph == .loop || row.glyph == .cron ? Aurora.text : Aurora.text2)
                    .lineLimit(2)
                if let command = row.command {
                    Text(verbatim: command)
                        .font(AuroraFont.mono(12.5, relativeTo: .caption))
                        .foregroundStyle(Aurora.text3)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                if let note = row.note {
                    Text(note)
                        .font(AuroraFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let trailing = row.trailing {
                Text(trailing)
                    .font(AuroraFont.mono(12.5, relativeTo: .caption))
                    .monospacedDigit()
                    .foregroundStyle(Aurora.text3)
                    .fixedSize()
                    .padding(.top, 2)
            }
        }
        .padding(.leading, row.nested ? 32 : 14)
        .padding(.trailing, 14)
        .padding(.vertical, 11)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.words(row))
        .accessibilityIdentifier("background-\(row.id)")
    }

    private static func symbol(_ glyph: BackgroundLook.Glyph) -> String {
        switch glyph {
        case .agent: "sparkle"
        case .shell: "apple.terminal"
        case .monitor: "waveform.path.ecg"
        case .task: "circle.dashed"
        case .loop: "arrow.triangle.2.circlepath"
        case .cron: "clock"
        }
    }

    /// The row read in words: what it is, its command, how it runs, and for how long or when.
    private static func words(_ row: BackgroundLook.Row) -> String {
        let time: String? = row.trailing.map { row.glyph == .loop || row.glyph == .cron ? "at \($0)" : "for \($0)" }
        return [row.label, row.command, row.note, time].compactMap { $0 }.joined(separator: ", ")
    }
}
