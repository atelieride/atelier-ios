#if DEBUG
import Foundation

/// `changes` and `diff` (protocol §6.2): the fake computer's changed files for aurora-web, the one project with any.
///
/// - the "Refactor the sidebar" session (s-refactor, in the sidebar-v2 worktree) changed three files: a text file
///   edited (`src/auth/session.ts`), a new one (`src/auth/refresh.ts`) and an image (`assets/logo.png`, binary);
/// - "Snapshot tests for rows" (s-tests, in the Review activity) rebuilt `dist/bundle.min.js`, one huge line;
/// - "Docs pass" (s-docs, in To review) wrote `docs/guide.md`;
/// - `README.md` was edited by hand: no session is named on it;
/// - `TODO.md`, new in the sidebar-v2 worktree, was written by hand too (untracked: git counts no lines for it). It
///   comes after the main checkout's authored files on the wire, but in its worktree's section on screen.
///
/// So This session lists 3 files and Whole project 7. `Session.changes` and `Project.changes` add up the same rows.
enum FakeChanges {
    static let project = "p-aurora"

    static let worktree = ChangeRepo(id: "r_aurora_sidebar", name: "sidebar-v2", branch: "feat/sidebar-v2",
                                     worktree: true)
    static let main = ChangeRepo(id: "r_aurora_main_ck", name: "aurora-web", branch: "main")

    static let refactor = ChangeAuthor(id: "s-refactor", color: "#A78BFA", title: "Refactor the sidebar")
    static let tests = ChangeAuthor(id: "s-tests", color: "#5EEAD4", title: "Snapshot tests for rows")
    static let docs = ChangeAuthor(id: "s-docs", color: "#F472B6", title: "Docs pass")

    static let sessionTS = "k_auth_session_ts_aaaa"
    static let refreshTS = "k_auth_refresh_ts_bbbb"
    static let logoPNG = "k_assets_logo_png_cccc"
    static let bundleJS = "k_dist_bundle_min_js_d"
    static let guideMD = "k_docs_guide_md_ffffff"
    static let readme = "k_readme_md_eeeeeeeeee"
    static let todoMD = "k_sidebar_todo_md_gggg"

    /// Those with authors first, then the hand edit, each group by repository then path, as the computer sends them.
    static let files: [ChangedFile] = [
        ChangedFile(key: logoPNG, repo: worktree.id, path: "assets/logo.png", kind: .modified, by: [refactor]),
        ChangedFile(key: refreshTS, repo: worktree.id, path: "src/auth/refresh.ts", kind: .added, added: 38,
                    removed: 0, by: [refactor]),
        ChangedFile(key: sessionTS, repo: worktree.id, path: "src/auth/session.ts", kind: .modified, added: 14,
                    removed: 6, by: [refactor]),
        ChangedFile(key: bundleJS, repo: main.id, path: "dist/bundle.min.js", kind: .modified, added: 1, removed: 1,
                    by: [tests]),
        ChangedFile(key: guideMD, repo: main.id, path: "docs/guide.md", kind: .added, added: 9, removed: 0, by: [docs]),
        ChangedFile(key: todoMD, repo: worktree.id, path: "TODO.md", kind: .untracked),
        ChangedFile(key: readme, repo: main.id, path: "README.md", kind: .modified, added: 3, removed: 1),
    ]

    static func counts(_ files: [ChangedFile]) -> ChangeCounts {
        ChangeCounts(files: files.count, added: files.reduce(0) { $0 + ($1.added ?? 0) },
                     removed: files.reduce(0) { $0 + ($1.removed ?? 0) })
    }

    /// What each session's `changes` say, and the project's.
    static func sessionCounts(_ id: String, in files: [ChangedFile] = FakeChanges.files) -> ChangeCounts? {
        let named = files.filter { $0.by.contains { $0.id == id } }
        return named.isEmpty ? nil : counts(named)
    }

    static var projectCounts: ChangeCounts { counts(files) }

    /// The diffs by key, as `hunks` on the wire: each line starts with its kind (" ", "+" or "-").
    static var hunks: [String: [[String: Any]]] { [
        sessionTS: [
            ["old": 21, "new": 21, "lines": [
                " export async function currentSession(store: TokenStore): Promise<Session | null> {",
                "   const token = await store.read()",
                "   if (!token) return null",
                "-  if (token.expiresAt < Date.now()) {",
                "-    await store.clear()",
                "-    return null",
                "-  }",
                "-  return { user: token.user, token: token.value }",
                "+  if (token.expiresAt - Date.now() < REFRESH_WINDOW_MS) {",
                "+    const next = await refreshToken(token)",
                "+    if (!next) {",
                "+      await store.clear()",
                "+      return null",
                "+    }",
                "+    await store.write(next)",
                "+    return toSession(next)",
                "+  }",
                "+  return toSession(token)",
                " }",
                " ",
                " export async function signOut(store: TokenStore): Promise<void> {",
            ]],
            ["old": 44, "new": 49, "lines": [
                " ",
                " function toSession(token: Token): Session {",
                "-  return { user: token.user, token: token.value }",
                "+  return { user: token.user, token: token.value, expiresAt: token.expiresAt }",
                " }",
                " ",
                "+const REFRESH_WINDOW_MS = 60_000",
            ]],
        ],
        refreshTS: [
            ["old": 0, "new": 1, "lines": [
                "+import type { Token } from './token'",
                "+",
                "+/** Trades a token that is about to expire for a fresh one; null when the server refuses it. */",
                "+export async function refreshToken(token: Token): Promise<Token | null> {",
                "+  const response = await fetch('/api/session/refresh', {",
                "+    method: 'POST',",
                "+    headers: { authorization: `Bearer ${token.value}` },",
                "+  })",
                "+  if (!response.ok) return null",
                "+  const body = (await response.json()) as { value: string; expiresIn: number }",
                "+  return { ...token, value: body.value, expiresAt: Date.now() + body.expiresIn * 1000 }",
                "+}",
            ]],
        ],
        guideMD: [
            ["old": 0, "new": 1, "lines": [
                "+# Working on the sidebar",
                "+",
                "+The sidebar lives in `src/sidebar/`.",
                "+",
                "+## Run it",
                "+",
                "+`npm start` serves the app on http://localhost:5173.",
                "+",
                "+## Test it",
            ]],
        ],
        todoMD: [
            ["old": 0, "new": 1, "lines": [
                "+# Sidebar v2",
                "+",
                "+- [x] Split the row",
                "+- [ ] Snapshot the rows",
            ]],
        ],
        readme: [
            ["old": 12, "new": 12, "lines": [
                " ## Development",
                " ",
                "-Run `npm start`.",
                "+Run `npm start`, then open http://localhost:5173.",
                "+The sidebar lives in `src/sidebar/`; its tests run with `npm test`.",
                "+Sign-in needs `AURORA_API` set (see `.env.example`).",
                " ",
                " ## Release",
            ]],
        ],
    ] }

    /// refresh.ts as a file over the computer's line cap: 2000 added lines, the rest left out (`cut`).
    static var cutHunks: [[String: Any]] {
        // Short lines: one line each on a phone.
        [["old": 0, "new": 1, "lines": (1...2000).map { "+const r\($0) = \($0)" }]]
    }

    /// The `changes` answer's fields, without the files `leaving` (committed since).
    static func listFields(rid: Int, leaving: Set<String> = []) -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func json<T: Encodable>(_ value: T) -> Any {
            (try? JSONSerialization.jsonObject(with: encoder.encode(value))) ?? []
        }
        let listed = files.filter { !leaving.contains($0.key) }
        return ["t": "changes", "rid": rid, "project": project, "repos": json([worktree, main]), "files": json(listed)]
    }

    /// The `diff` answer's fields for a key; nil when no such file is changed. `cut`: refresh.ts over the line cap.
    static func diffFields(key: String, rid: Int, cut: Bool = false) -> [String: Any]? {
        guard files.contains(where: { $0.key == key }) else { return nil }
        var message: [String: Any] = ["t": "diff", "rid": rid, "key": key, "hunks": hunks[key] ?? []]
        if key == logoPNG { message["binary"] = true }
        if key == bundleJS { message["large"] = true }
        if cut, key == refreshTS {
            message["hunks"] = cutHunks
            message["cut"] = true
        }
        return message
    }
}

extension FakeHost {
    static let changesClosedMessage = "Open this project's window on the computer to see its changes."
    static let changesReadingMessage = "Atelier is still reading this project's changes."

    /// A window that just opened answers "still reading" until git has read it (`changesReading`).
    private func stillReading(_ rid: Int, _ link: FakeHostLink) -> Bool {
        guard options.changesReading > 0 else { return false }
        options.changesReading -= 1
        refuse(rid, "busy", Self.changesReadingMessage, link)
        return true
    }

    func receiveChanges(_ message: [String: Any], rid: Int, link: FakeHostLink) {
        guard options.changes else { return refuse(rid, "invalid", Self.notUnderstood, link) }
        guard let project = message["project"] as? String, let listed = projects.first(where: { $0.id == project }) else {
            return refuse(rid, "not-found", "No such project.", link)
        }
        guard listed.open, !options.changesClosed else { return refuse(rid, "invalid", Self.changesClosedMessage, link) }
        changesAskedAt.append(stateVersion)
        if stillReading(rid, link) { return }
        if options.changesBusy > 0 {
            options.changesBusy -= 1
            return refuse(rid, "busy", "Too many requests; try again in a moment.", link)
        }
        guard !options.changesFail else { return refuse(rid, "failed", "The changes couldn't be read.", link) }
        if let after = options.changesFailAfter, changesAnswered >= after {
            return refuse(rid, "failed", "The changes couldn't be read.", link)
        }
        changesAnswered += 1
        // Only aurora-web has anything changed; a gone file stops being listed once its diff was refused.
        let gone: Set<String> = changesGoneRefused ? Set([options.changesGone].compactMap { $0 }) : []
        var fields = FakeChanges.listFields(rid: rid, leaving: gone)
        if project != FakeChanges.project {
            fields["project"] = project
            fields["repos"] = []
            fields["files"] = []
        }
        let lag = options.changesLag
        guard lag > .zero else { return link.deliver(Self.json(fields)) }
        Task { [weak link] in
            try? await Task.sleep(for: lag)
            link?.deliver(Self.json(fields))
        }
    }

    func receiveDiff(_ message: [String: Any], rid: Int, link: FakeHostLink) {
        guard options.changes else { return refuse(rid, "invalid", Self.notUnderstood, link) }
        guard let project = message["project"] as? String, let listed = projects.first(where: { $0.id == project }) else {
            return refuse(rid, "not-found", "No such project.", link)
        }
        guard listed.open, !options.changesClosed else { return refuse(rid, "invalid", Self.changesClosedMessage, link) }
        if stillReading(rid, link) { return }
        if let after = options.changesDiffFailAfter, diffsAnswered >= after {
            return refuse(rid, "failed", "The file couldn't be read.", link)
        }
        let key = message["key"] as? String
        // Committed between the list and the tap.
        if let key, key == options.changesGone {
            changesGoneRefused = true
            recountChanges(without: [key])
            return refuse(rid, "not-found", "That file is no longer changed.", link)
        }
        guard project == FakeChanges.project, let key,
              let fields = FakeChanges.diffFields(key: key, rid: rid, cut: options.changesCut) else {
            return refuse(rid, "not-found", "That file is no longer changed.", link)
        }
        diffsAnswered += 1
        link.deliver(Self.json(fields))
    }
}
#endif
