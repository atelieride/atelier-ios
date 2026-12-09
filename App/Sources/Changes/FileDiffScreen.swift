import AtelierCore
import SwiftUI

/// One changed file's lines, pushed from the Changes list: its changed parts with a few lines around, each under
/// "Line <n>", removed rows rose and added rows green, long lines wrapping; previous and next go through the files the
/// list shows ("2 of 4"). A binary file, one too large for the computer to diff, or one committed since the list was
/// read say so instead of showing an empty page. The lines are read again when the file's counts change while it is
/// open, when the computer is back online, and on a pull; a read again that fails keeps the lines on screen and says
/// so in a notice.
struct FileDiffScreen: View {
    let model: ChangesModel
    let connection: ComputerConnection
    /// The file on screen, by its key.
    @State private var key: String
    @State private var shown = Shown.loading
    /// The file whose lines are on screen: reading the same file again keeps them until the new ones come.
    @State private var shownKey: String?
    /// Bumped each time something new shows, for the crossfade.
    @State private var version = 0
    /// The lines on screen made into rows, once per answer: what else changes on screen (the list's counts, the bar)
    /// never maps a long diff again.
    @State private var prepared: PreparedDiff?
    /// The file as last listed, kept once the list no longer has it (committed meanwhile).
    @State private var lastListed: ChangedFile?
    /// Why the last read of the lines on screen failed: said over them, which stay, until dismissed or until a read
    /// works.
    @State private var refreshFailure: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.motionReduced) private var reduced

    enum Shown {
        case loading
        case state(FileDiffState)
    }

    init(model: ChangesModel, connection: ComputerConnection, start: String) {
        self.model = model
        self.connection = connection
        _key = State(initialValue: start)
    }

    /// The file as the list has it now.
    private var listed: ChangedFile? {
        guard case .loaded(let list) = model.state else { return nil }
        return list.files.first { $0.key == key }
    }

    private var file: ChangedFile? { listed ?? (lastListed?.key == key ? lastListed : nil) }

    /// Where the file is among those the list shows.
    private var index: Int? { model.files.firstIndex { $0.key == key } }

    /// What the lines depend on: the file, its counts as the list last said them (a change reads them again), and
    /// whether the computer is reachable (back online, they are read again).
    private struct Watch: Equatable {
        var key: String
        var added: Int?
        var removed: Int?
        var listed: Bool
        var online: Bool
    }

    private var watch: Watch {
        Watch(key: key, added: listed?.added, removed: listed?.removed, listed: listed != nil,
              online: connection.status == .online)
    }

    var body: some View {
        ZStack { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Aurora.bg1.ignoresSafeArea())
            .animation(reduced ? nil : Aurora.medium, value: version)
            // The bar's name and what a test finds it by; the principal item draws it.
            .navigationTitle(file?.name ?? "File")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { title }
            }
            .toolbarBackground(Aurora.bg1, for: .navigationBar)
            // At the bottom, not in the bar: there the buttons get a finger's 44 pt (the bar holds its items to 36),
            // and the thumb reaches them.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 10) {
                    if let refreshFailure {
                        RefreshFailedNotice(message: refreshFailure, id: "change-file-refresh-failed") {
                            self.refreshFailure = nil
                        }
                        .transition(reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                    stepper
                }
                .padding(.bottom, 6)
                .animation(reduced ? Aurora.fast : Aurora.medium, value: refreshFailure)
            }
            .sensoryFeedback(.error, trigger: refreshFailure) { _, new in new != nil }
            .task(id: watch) {
                // Offline, the lines on screen stay as they are: they are read again once the computer is back.
                if !watch.online, shownKey == key { return }
                await read()
            }
            .onChange(of: listed, initial: true) { _, listed in
                if let listed { lastListed = listed }
            }
            .sensoryFeedback(.selection, trigger: key)
    }

    /// Reads the file's lines. Another file shows its own from the start; the same one again keeps what is on screen
    /// until the new lines come, and through a failure that says nothing about the file (a dropped link), which a
    /// notice says over them.
    private func read() async {
        let key = self.key
        let again = shownKey == key
        if !again {
            shown = .loading
            refreshFailure = nil
        }
        let state = await model.diff(key)
        guard !Task.isCancelled, key == self.key else { return }
        if again, case .failed(let message) = state, case .state(.loaded) = shown {
            refreshFailure = message
            AccessibilityNotification.Announcement("Couldn't refresh. \(message)").post()
            return
        }
        refreshFailure = nil
        version += 1
        if case .loaded(let diff) = state { prepared = PreparedDiff(diff, version: version) } else { prepared = nil }
        shown = .state(state)
        shownKey = key
    }

    /// The list again, then the file.
    private func refresh() async {
        await model.load()
        await read()
    }

    // MARK: Bar

    /// The file's name, and under it its folder and lines.
    private var title: some View {
        let folder = file.map(ChangeWords.folder) ?? ""
        return VStack(spacing: 1) {
            Text(file?.name ?? "")
                .font(AuroraFont.ui(16, .semibold, relativeTo: .headline))
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 6) {
                if !folder.isEmpty {
                    Text(verbatim: folder)
                        .font(AuroraFont.mono(12, relativeTo: .caption))
                        .foregroundStyle(Aurora.text3)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                LineCounts(added: file?.added, removed: file?.removed, size: 12)
            }
        }
        // The bar keeps its height: past this size the two lines would be cut.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(file.map { file in
            [file.name, folder.isEmpty ? nil : folder, ChangeWords.lines(added: file.added, removed: file.removed)]
                .compactMap { $0 }.joined(separator: ", ")
        } ?? "")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("change-file-title")
    }

    /// Previous, "2 of 4" and next through the files the list shows, in a floating pill.
    private var stepper: some View {
        let files = model.files
        let index = self.index
        return HStack(spacing: 0) {
            step("chevron.up", label: "Previous file", id: "change-file-previous",
                 to: index.flatMap { $0 > 0 ? files[$0 - 1].key : nil })
            if let index {
                Text(verbatim: "\(index + 1) of \(files.count)")
                    .font(AuroraFont.mono(13, relativeTo: .footnote))
                    .monospacedDigit()
                    .foregroundStyle(Aurora.text2)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("change-file-position")
            }
            step("chevron.down", label: "Next file", id: "change-file-next",
                 to: index.flatMap { $0 + 1 < files.count ? files[$0 + 1].key : nil })
        }
        .padding(.horizontal, 4)
        .background(Capsule().fill(Aurora.bgFloat))
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
        .shadow(color: Aurora.shade(0.4), radius: 14, y: 6)
        // The pill stays a pill: past this size it would cover the lines.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private func step(_ symbol: String, label: String, id: String, to target: String?) -> some View {
        Button {
            if let target { key = target }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                // A finger's room to tap, whatever the glyph's size.
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .foregroundStyle(target == nil ? Aurora.text4 : Aurora.violetLight)
        .disabled(target == nil)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch shown {
        case .loading:
            PatientProgress(text: "Reading the lines…", id: "change-file-loading")
                .transition(.opacity)
        case .state(.loaded(let diff)):
            loaded(diff)
                .transition(.opacity)
        case .state(.noLongerChanged):
            CenteredScroll(refresh: refresh) {
                ChangesNotice(symbol: "checkmark.circle", tint: Aurora.done, title: "No longer changed",
                              message: "It was committed or put back on the computer since the list was read.",
                              id: "change-file-gone") {
                    Button {
                        dismiss()
                        // The list drops it.
                        Task { await model.load() }
                    } label: {
                        Text("Back").padding(.horizontal, 28)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .fixedSize()
                    .accessibilityIdentifier("change-file-back")
                }
            }
            .transition(.opacity)
        case .state(.closedWindow):
            CenteredScroll(refresh: refresh) {
                ChangesNotice(symbol: "macwindow", title: "The project's window is closed",
                              message: "Open this project's window on the computer to see its changes.",
                              id: "change-file-closed") {
                    OpenWindowButton(connection: connection, project: model.project) { await refresh() }
                }
            }
            .transition(.opacity)
        case .state(.failed(let message)):
            CenteredScroll(refresh: refresh) {
                ChangesNotice(symbol: "exclamationmark.triangle", tint: Aurora.error, title: "Couldn't read the file",
                              message: message, id: "change-file-failed") {
                    RetryButton(id: "change-file-retry") { await read() }
                }
            }
            .transition(.opacity)
        }
    }

    @ViewBuilder private func loaded(_ diff: FileDiff) -> some View {
        if diff.binary {
            CenteredScroll(refresh: refresh) {
                ChangesNotice(symbol: "doc", title: "Binary file", message: "Its changes aren't lines of text.",
                              id: "change-file-binary")
            }
        } else if diff.large {
            CenteredScroll(refresh: refresh) {
                ChangesNotice(symbol: "doc.text", title: "Too large to show here",
                              message: "Read it on the computer.", id: "change-file-large")
            }
        } else if diff.hunks.isEmpty {
            CenteredScroll(refresh: refresh) {
                if file?.kind == .deleted {
                    ChangesNotice(symbol: "trash", tint: Aurora.error, title: "Deleted",
                                  message: "It had no lines.", id: "change-file-deleted")
                } else {
                    ChangesNotice(symbol: "equal.circle", title: "No lines changed",
                                  message: "Only something git keeps about the file changed.", id: "change-file-same")
                }
            }
        } else if let prepared {
            DiffBody(prepared: prepared, refresh: refresh)
                // Drawn again only for a new answer.
                .equatable()
                // Another file starts at its top; the same one read again keeps its place.
                .id(shownKey)
        }
    }
}

/// One row of a file's box: a hunk's head, or one of its lines. The box lists them flat, one lazy row each: nested
/// ForEach in a lazy stack left a hunk's lines undrawn under its head.
private struct DiffRow: Identifiable {
    enum Content {
        /// Where the hunk starts, and whether it is the first.
        case head(line: Int, first: Bool)
        /// A line and the number its column shows.
        case line(AtelierCore.DiffLine, number: Int?)
    }

    let id: Int
    let content: Content

    /// The rows of a diff. The number column reads the new file, upward: a removed line has no number there, but in
    /// a hunk of removed lines only (a deleted file) each shows its old number, which reads upward as well.
    static func rows(_ diff: FileDiff) -> [DiffRow] {
        var rows: [DiffRow] = []
        for (index, hunk) in diff.hunks.enumerated() {
            // A new file's lines start at 1 in the new file, a deleted one's in the old.
            let start = hunk.new > 0 ? hunk.new : max(hunk.old, 1)
            rows.append(DiffRow(id: rows.count, content: .head(line: start, first: index == 0)))
            let removedOnly = hunk.lines.allSatisfy { $0.kind == .removed }
            for line in hunk.lines {
                let number = line.kind == .removed ? (removedOnly ? line.oldNumber : nil) : line.newNumber
                rows.append(DiffRow(id: rows.count, content: .line(line, number: number)))
            }
        }
        return rows
    }
}

/// A diff's rows and the width of its numbers, made once per answer (`version`).
private struct PreparedDiff {
    let version: Int
    let rows: [DiffRow]
    /// How many digits the widest number shown has, two at least.
    let digits: Int
    let cut: Bool

    init(_ diff: FileDiff, version: Int) {
        self.version = version
        rows = DiffRow.rows(diff)
        let widest = rows.reduce(0) { widest, row in
            if case .line(_, let number?) = row.content { return max(widest, number) }
            return widest
        }
        digits = max(2, String(widest).count)
        cut = diff.cut
    }
}

/// A file's hunks in one box: each under its "Line <n>" head, every line with its number, its sign and its text,
/// wrapping. Lazy, so a long diff shows at once. Equal for the same answer, so it is drawn again only for a new one.
private struct DiffBody: View, Equatable {
    let prepared: PreparedDiff
    let refresh: () async -> Void
    /// A digit's width in the lines' font: JetBrains Mono's glyphs are 0.6 em wide (7.5 pt at 12.5 pt), with a little
    /// room for rounding.
    @ScaledMetric(relativeTo: .footnote) private var digit: CGFloat = 7.8

    /// Compared outside the main actor: only the answer's number, a plain value.
    nonisolated static func == (lhs: DiffBody, rhs: DiffBody) -> Bool { lhs.version == rhs.version }

    private let version: Int

    init(prepared: PreparedDiff, refresh: @escaping () async -> Void) {
        self.prepared = prepared
        self.refresh = refresh
        version = prepared.version
    }

    var body: some View {
        let box = RoundedRectangle(cornerRadius: Aurora.radiusCard, style: .continuous)
        let numberWidth = CGFloat(prepared.digits) * digit
        ScrollView {
            VStack(spacing: 14) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(prepared.rows) { row in
                        switch row.content {
                        case .head(let line, let first):
                            HunkHead(line: line, first: first)
                        case .line(let line, let number):
                            DiffLineRow(line: line, number: number, numberWidth: numberWidth, signWidth: digit)
                        }
                    }
                }
                .padding(.bottom, 4)
                .background(box.fill(Aurora.bg0))
                .clipShape(box)
                .overlay(box.strokeBorder(Aurora.line, lineWidth: 1))
                if prepared.cut {
                    HStack(spacing: 7) {
                        Image(systemName: "scissors")
                            .font(.system(size: 12, weight: .semibold))
                        Text("The rest of this file isn't shown on the phone.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(AuroraFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text4)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("The rest of this file isn't shown on the phone.")
                    .accessibilityIdentifier("change-file-cut")
                }
            }
            .padding(12)
        }
        .refreshable { await refresh() }
    }
}

/// A hunk's head: where it starts in the file.
private struct HunkHead: View {
    let line: Int
    let first: Bool

    var body: some View {
        Text(verbatim: "Line \(line)")
            .font(AuroraFont.mono(12, relativeTo: .caption))
            .foregroundStyle(Aurora.text3)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Aurora.bg1)
            .overlay(alignment: .bottom) { Rectangle().fill(Aurora.line).frame(height: 1) }
            .overlay(alignment: .top) {
                if !first { Rectangle().fill(Aurora.line).frame(height: 1) }
            }
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("diff-hunk")
    }
}

/// One line: the number its column shows (`DiffRow.rows`), its sign and its text, on the wash of its kind as the
/// conversation's diffs draw them.
private struct DiffLineRow: View {
    let line: AtelierCore.DiffLine
    let number: Int?
    let numberWidth: CGFloat
    let signWidth: CGFloat

    var body: some View {
        let kind = Self.kind(line.kind)
        let ink = DiffView.ink(kind)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // Never wrapped: at its natural width, right-aligned in its column (a column a hair narrower than the
            // font's rounding would otherwise break "21" in two).
            Text(verbatim: number.map(String.init) ?? "")
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(line.kind == .context ? Aurora.text4 : ink.opacity(0.6))
                .frame(width: numberWidth, alignment: .trailing)
                .padding(.trailing, 8)
            Text(verbatim: Self.sign(line.kind))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(line.kind == .context ? Aurora.text4 : ink)
                .frame(width: signWidth, alignment: .leading)
                .padding(.trailing, 6)
            // An empty line still takes a line's height.
            Text(verbatim: line.text.isEmpty ? " " : line.text)
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(AuroraFont.mono(12.5, relativeTo: .footnote))
        .lineSpacing(3)
        .padding(.leading, 4)
        .padding(.trailing, 10)
        .padding(.vertical, 2)
        .background(DiffView.wash(kind))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(line, number: number))
        .accessibilityIdentifier("diff-\(Self.name(line.kind))")
    }

    /// The conversation's diff kinds, whose colors these lines wear.
    private static func kind(_ kind: AtelierCore.DiffLine.Kind) -> DiffLine.Kind {
        switch kind {
        case .added: .added
        case .removed: .removed
        case .context: .context
        }
    }

    private static func sign(_ kind: AtelierCore.DiffLine.Kind) -> String {
        switch kind {
        case .added: "+"
        case .removed: "−"
        case .context: " "
        }
    }

    private static func name(_ kind: AtelierCore.DiffLine.Kind) -> String {
        switch kind {
        case .added: "added"
        case .removed: "removed"
        case .context: "context"
        }
    }

    /// "Added, line 24: return toSession(next)", "Removed: return null" (its number as the column shows it); a blank
    /// line says so.
    private static func spoken(_ line: AtelierCore.DiffLine, number: Int?) -> String {
        let word = switch line.kind {
        case .added: "Added"
        case .removed: "Removed"
        case .context: "Unchanged"
        }
        let text = line.text.trimmingCharacters(in: .whitespaces)
        let place = number.map { ", line \($0)" } ?? ""
        return "\(word)\(place): \(text.isEmpty ? "blank" : text)"
    }
}
