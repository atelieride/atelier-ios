import AtelierCore
import SwiftUI

/// What the Changes sheet and the file screen say about a changed file, in words and short labels.
enum ChangeWords {
    /// The folder as a row shows it: without its trailing `/`; empty at the repository's root.
    static func folder(_ file: ChangedFile) -> String {
        file.folder.hasSuffix("/") ? String(file.folder.dropLast()) : file.folder
    }

    /// The tag beside a file that isn't simply modified.
    static func tag(_ kind: ChangeKind) -> String? {
        switch kind {
        case .added, .untracked: "New"
        case .deleted: "Deleted"
        case .renamed: "Renamed"
        case .modified, .conflicted: nil
        }
    }

    /// Under the name, after the folder: the other sessions that touched a file this session touched ("also …"), or
    /// the sessions that touched a file this session didn't ("by …"). Nothing for a file no session is named on.
    static func others(_ file: ChangedFile, session: String) -> String? {
        let mine = file.by.contains { $0.id == session }
        let others = file.by.filter { $0.id != session }.map(\.title).filter { !$0.isEmpty }
        guard let first = others.first else { return nil }
        let names = others.count == 1 ? first : "\(first) and \(others.count - 1) more"
        return mine ? "also \(names)" : "by \(names)"
    }

    /// "14 lines added, 6 removed", "1 line added", "3 removed"; nil when git has no counts (binary, untracked).
    static func lines(added: Int?, removed: Int?) -> String? {
        let added = added ?? 0, removed = removed ?? 0
        switch (added, removed) {
        case (0, 0): return nil
        case (_, 0): return "\(added) \(added == 1 ? "line" : "lines") added"
        case (0, _): return "\(removed) \(removed == 1 ? "line" : "lines") removed"
        default: return "\(added) \(added == 1 ? "line" : "lines") added, \(removed) removed"
        }
    }

    /// "3 files", "1 file".
    static func files(_ counts: ChangeCounts) -> String { "\(counts.files) \(counts.files == 1 ? "file" : "files")" }

    /// "3 files changed, 52 lines added, 6 removed. Opens the changes." for the pill and the popup's button.
    static func spoken(_ counts: ChangeCounts) -> String {
        let lines = lines(added: counts.added, removed: counts.removed).map { ", " + $0 } ?? ""
        return "\(files(counts)) changed\(lines). Opens the changes."
    }

    /// "changed by Refactor the sidebar, maybe Docs pass": the sessions named on the file, the unsure ones as such.
    static func authors(_ by: [ChangeAuthor]) -> String? {
        let names = by.filter { !$0.title.isEmpty }.map { $0.unsure ? "maybe \($0.title)" : $0.title }
        return names.isEmpty ? nil : "changed by " + names.joined(separator: ", ")
    }

    /// A row read aloud: "session.ts, src/auth, 14 lines added, 6 removed, changed by Refactor the sidebar".
    static func spoken(_ file: ChangedFile) -> String {
        let folder = folder(file)
        let tag = tag(file.kind).map { $0 == "New" ? "new file" : $0.lowercased() }
        return [file.name, folder.isEmpty ? nil : folder, tag, lines(added: file.added, removed: file.removed),
                authors(file.by)]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// A short label for a file's type, from its extension, in a color for its family: code sky as the computer's
/// Changes draws it, pictures pink, the rest quiet.
struct FileBadge: View {
    let name: String
    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 30

    var body: some View {
        let ext = Self.ext(name)
        Group {
            if let ext {
                Text(verbatim: ext.count <= 4 ? ext.uppercased() : String(ext.prefix(3)).uppercased())
                    .font(AuroraFont.mono(11, .semibold, relativeTo: .caption))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            } else {
                Image(systemName: "doc")
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .foregroundStyle(Self.tint(ext))
        .frame(width: width)
        .accessibilityHidden(true)
    }

    private static func ext(_ name: String) -> String? {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let ext = name[name.index(after: dot)...]
        return ext.isEmpty ? nil : ext.lowercased()
    }

    private static let code: Set<String> = [
        "ts", "tsx", "js", "jsx", "mjs", "cjs", "swift", "py", "rb", "go", "rs", "java", "kt", "kts", "c", "h", "cc",
        "cpp", "hpp", "m", "mm", "cs", "php", "sh", "zsh", "bash", "lua", "dart", "scala", "vue", "svelte", "astro",
        "css", "scss", "html", "sql",
    ]
    private static let pictures: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "ico", "icns", "pdf", "mp4", "mov", "mp3", "wav",
    ]

    private static func tint(_ ext: String?) -> Color {
        guard let ext else { return Aurora.text3 }
        if code.contains(ext) { return Aurora.working }
        if pictures.contains(ext) { return Aurora.pink }
        return Aurora.text3
    }
}

/// The sessions that changed a file, a dot each in its color (a ring for one only maybe responsible); past three, how
/// many more.
struct AuthorDots: View {
    let by: [ChangeAuthor]
    @ScaledMetric(relativeTo: .caption) private var size: CGFloat = 8

    var body: some View {
        HStack(spacing: 3) {
            ForEach(by.prefix(3)) { author in
                let color = Aurora.sessionColor(author.color.isEmpty ? nil : author.color)
                Group {
                    if author.unsure {
                        Circle().strokeBorder(color, lineWidth: 1.5)
                    } else {
                        Circle().fill(color)
                    }
                }
                .frame(width: size, height: size)
            }
            if by.count > 3 {
                Text(verbatim: "+\(by.count - 3)")
                    .font(AuroraFont.mono(11, relativeTo: .caption))
                    .foregroundStyle(Aurora.text4)
            }
        }
        .accessibilityHidden(true)
    }
}

/// "+14 −6": added lines green, removed rose; either left out at 0, and nothing for a file git has no counts for.
struct LineCounts: View {
    let added: Int?
    let removed: Int?
    var size: CGFloat = 12.5

    var body: some View {
        HStack(spacing: 6) {
            if let added, added > 0 {
                Text(verbatim: "+\(added)").foregroundStyle(Aurora.doneSoft)
            }
            if let removed, removed > 0 {
                Text(verbatim: "−\(removed)").foregroundStyle(Aurora.textError)
            }
        }
        .font(AuroraFont.mono(size, relativeTo: .caption))
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }
}

/// New, Deleted or Renamed, as a small pill in its tone.
struct KindTag: View {
    let kind: ChangeKind

    var body: some View {
        if let tag = ChangeWords.tag(kind) {
            Text(tag)
                .font(AuroraFont.ui(11, .semibold, relativeTo: .caption2))
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(tint.opacity(0.13)))
                .accessibilityHidden(true)
        }
    }

    /// The pill's hue: rose for a deleted file, sky for a renamed one, green for a new one.
    private var tint: Color {
        switch kind {
        case .deleted: Aurora.error
        case .renamed: Aurora.working
        default: Aurora.done
        }
    }

    /// Its words, in the hue's tint that reads on its soft fill.
    private var ink: Color {
        switch kind {
        case .deleted: Aurora.textError
        case .renamed: Aurora.workingSoft
        default: Aurora.doneSoft
        }
    }
}

/// One changed file in the list: its type, name and folder (with the other sessions that touched it), then its tag,
/// the dots of the sessions that changed it and its lines. At the largest text sizes the right side goes under the
/// name, which keeps its width.
struct ChangedFileRow: View {
    let file: ChangedFile
    /// The session the sheet is about: its own dot needs no "also".
    let session: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let others = ChangeWords.others(file, session: session)
        let folder = ChangeWords.folder(file)
        HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: 12) {
            FileBadge(name: file.name)
                .padding(.top, typeSize.isAccessibilitySize ? 3 : 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(AuroraFont.ui(16, .medium, relativeTo: .body))
                    .foregroundStyle(file.kind == .deleted ? Aurora.text3 : Aurora.text)
                    .strikethrough(file.kind == .deleted, color: Aurora.text4)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    .truncationMode(.middle)
                if !folder.isEmpty || others != nil {
                    notes(folder: folder, others: others)
                        .font(AuroraFont.mono(12, relativeTo: .caption))
                        .foregroundStyle(Aurora.text3)
                }
                if typeSize.isAccessibilitySize { trailing.padding(.top, 4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The line between rows starts under the name, not under the badge.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            if !typeSize.isAccessibilitySize { trailing }
        }
        .padding(.leading, 14)
        .padding(.trailing, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 62)
        .contentShape(Rectangle())
    }

    /// The folder, then the other sessions: on one line the folder keeps its room and the sessions give way; at the
    /// largest text sizes one under the other.
    @ViewBuilder private func notes(folder: String, others: String?) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                if !folder.isEmpty { Text(verbatim: folder).lineLimit(3).truncationMode(.head) }
                if let others { Text(verbatim: others).lineLimit(3) }
            }
        } else {
            HStack(spacing: 0) {
                if !folder.isEmpty {
                    Text(verbatim: folder)
                        .truncationMode(.head)
                        .layoutPriority(1)
                }
                if let others {
                    Text(verbatim: folder.isEmpty ? others : " · \(others)")
                        .truncationMode(.tail)
                }
            }
            .lineLimit(1)
        }
    }

    private var trailing: some View {
        HStack(spacing: 7) {
            KindTag(kind: file.kind)
            AuthorDots(by: file.by)
            LineCounts(added: file.added, removed: file.removed)
        }
    }
}

/// A repository's head over its files, when the shown files come from more than one: its name (a linked worktree's
/// in the worktree's color, with its glyph) and its branch.
struct RepoHeader: View {
    let repo: ChangeRepo

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: repo.worktree ? "arrow.triangle.branch" : "folder")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(repo.worktree ? Aurora.worktree : Aurora.text4)
            Text(repo.name)
                .font(AuroraFont.ui(13, .semibold, relativeTo: .footnote))
                .foregroundStyle(repo.worktree ? Aurora.worktreeText : Aurora.text2)
                .lineLimit(1)
            if let branch = repo.branch {
                Text(verbatim: branch)
                    .font(AuroraFont.mono(12, relativeTo: .caption))
                    .foregroundStyle(Aurora.text4)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .textCase(nil)
        .padding(.leading, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([repo.worktree ? "Worktree \(repo.name)" : "Repository \(repo.name)",
                             repo.branch.map { "branch \($0)" }].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("changes-repo-\(repo.id)")
    }
}

/// What stands in for the files or a file's lines when there are none to show: a glyph in a soft ring, what it is,
/// why, and what can be done.
struct ChangesNotice<Actions: View>: View {
    let symbol: String
    var tint: Color = Aurora.violetSoft
    let title: String
    var message: String?
    let id: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.1))
                Circle().strokeBorder(tint.opacity(0.3), lineWidth: 1)
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(tint)
            }
            .frame(width: 64, height: 64)
            .accessibilityHidden(true)
            .padding(.bottom, 2)
            Text(title)
                .font(AuroraFont.ui(18, .semibold, relativeTo: .headline))
                .foregroundStyle(Aurora.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .font(AuroraFont.ui(15, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 10) { actions }
                .padding(.top, 6)
        }
        .frame(maxWidth: 380)
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }
}

extension ChangesNotice where Actions == EmptyView {
    init(symbol: String, tint: Color = Aurora.violetSoft, title: String, message: String? = nil, id: String) {
        self.init(symbol: symbol, tint: tint, title: title, message: message, id: id) { EmptyView() }
    }
}

/// A read again that failed (the list's pull, a file's lines), over what stays on screen as it was: a floating card
/// with a rim in the waiting colour, as the conversation's notices are, until dismissed.
struct RefreshFailedNotice: View {
    let message: String
    /// Its identifier; its × is `<id>-dismiss`.
    var id = "changes-refresh-failed"
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.clockwise.circle")
                .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Aurora.waiting)
                .accessibilityHidden(true)
            Text("Couldn't refresh. \(message)")
                .font(AuroraFont.ui(14, relativeTo: .subheadline))
                .foregroundStyle(Aurora.text2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Aurora.text3)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle().inset(by: -10))
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityLabel("Dismiss")
            .accessibilityIdentifier("\(id)-dismiss")
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: Aurora.radiusCard, style: .continuous).fill(Aurora.bgFloat)
        }
        // Blurred under its fill, as floating surfaces are: over a file's lines their text would show through.
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Aurora.radiusCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Aurora.radiusCard, style: .continuous)
                .strokeBorder(Aurora.waiting.opacity(0.5), lineWidth: 1)
        }
        .shadow(color: Aurora.shade(0.35), radius: 14, y: 6)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }
}

/// Waiting on the computer: nothing for a moment, since most answers come sooner and a spinner that flashes reads as
/// a stutter, then the brand spinner over a line saying what. It fades in, which Reduce Motion keeps.
struct PatientProgress: View {
    let text: String
    let id: String
    @State private var shows = false

    var body: some View {
        ProgressMessage(text)
            .opacity(shows ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(250))
                withAnimation(Aurora.medium) { shows = true }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(id)
    }
}

/// Open Window, for a project whose window is closed on the computer: asks the computer to open it, then reads again.
struct OpenWindowButton: View {
    let connection: ComputerConnection
    let project: String
    let opened: () async -> Void
    @State private var opening = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 8) {
            Button {
                Task { await open() }
            } label: {
                HStack(spacing: 8) {
                    if opening {
                        ProgressView().tint(Aurora.onBrand)
                    } else {
                        Image(systemName: "macwindow")
                    }
                    Text("Open Window")
                }
                .padding(.horizontal, 24)
            }
            .buttonStyle(PrimaryButtonStyle())
            .fixedSize()
            .disabled(opening)
            .accessibilityIdentifier("changes-open-window")
            if let failure {
                Text(failure)
                    .font(AuroraFont.ui(13.5, relativeTo: .footnote))
                    .foregroundStyle(Aurora.textError)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("changes-open-window-failed")
            }
        }
    }

    private func open() async {
        opening = true
        failure = nil
        defer { opening = false }
        do {
            try await connection.openWindow(project)
            await opened()
        } catch RequestError.host(_, let message) where !message.isEmpty {
            failure = message
        } catch {
            failure = "Couldn't reach \(connection.computer.name)."
        }
    }
}

/// Try Again, under a failure: a spinner in its place while it tries.
struct RetryButton: View {
    let id: String
    let retry: () async -> Void
    @State private var trying = false

    var body: some View {
        Button {
            Task {
                trying = true
                await retry()
                trying = false
            }
        } label: {
            ZStack {
                Text("Try Again").opacity(trying ? 0 : 1)
                if trying { ProgressView().tint(Aurora.violetLight) }
            }
        }
        .buttonStyle(QuietButtonStyle())
        .disabled(trying)
        .accessibilityLabel("Try Again")
        .accessibilityValue(trying ? "Trying" : "")
        .accessibilityIdentifier(id)
    }
}
