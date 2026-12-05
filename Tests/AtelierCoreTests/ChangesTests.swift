import Foundation
import notify
import Testing
@testable import AtelierCore

@MainActor
@Suite("A project's changes: the models, the two requests, the scopes, the observable model")
struct ChangesTests {
    // MARK: Decoding

    @Test("a changes answer reads its repos, files, authors and what was left out")
    func decodesChanges() throws {
        let json = #"""
        {"t":"changes","rid":4,"project":"p1","more":12,
         "repos":[{"id":"r1","name":"aurora-web","branch":"main"},
                  {"id":"r2","name":"sidebar-v2","branch":null,"worktree":true}],
         "files":[{"key":"k1","repo":"r1","path":"src/auth/session.ts","kind":"M","added":14,"removed":6,
                   "by":[{"id":"s1","color":"#A78BFA","title":"Refactor","unsure":true},
                         {"id":"s2","color":"#5EEAD4","title":"Tests"}]},
                  {"key":"k2","repo":"r1","path":"new name.ts","from":"old name.ts","kind":"R","by":[]},
                  {"key":"k3","repo":"r2","path":"README.md","kind":"?","by":[]}]}
        """#
        let message = try MessageCodingTests.decode(json)
        guard case .changes(let rid, let list) = message else { Issue.record("not changes: \(message)"); return }
        #expect(rid == 4 && list.project == "p1" && list.more == 12)
        #expect(list.repos == [ChangeRepo(id: "r1", name: "aurora-web", branch: "main"),
                               ChangeRepo(id: "r2", name: "sidebar-v2", branch: nil, worktree: true)])
        let first = list.files[0]
        #expect(first.kind == .modified && first.added == 14 && first.removed == 6 && first.from == nil)
        #expect(first.by == [ChangeAuthor(id: "s1", color: "#A78BFA", title: "Refactor", unsure: true),
                             ChangeAuthor(id: "s2", color: "#5EEAD4", title: "Tests")])
        #expect(first.name == "session.ts" && first.folder == "src/auth/")
        #expect(list.files[1].kind == .renamed && list.files[1].from == "old name.ts" && list.files[1].added == nil)
        #expect(list.files[2].kind == .untracked && list.files[2].folder == "" && list.files[2].name == "README.md")
        #expect(list.repo(of: list.files[2])?.name == "sidebar-v2")
    }

    @Test("what was left out: a session's or an activity's own only past an authored last file, never git's truncated")
    func leftOut() throws {
        let json = #"""
        {"t":"changes","rid":1,"project":"p1","repos":[],"more":50,"truncated":30,
         "files":[{"key":"k1","repo":"r1","path":"a.ts","kind":"M","by":[{"id":"s1","color":"#A78BFA","title":"t"}]}]}
        """#
        guard case .changes(_, let list) = try MessageCodingTests.decode(json) else {
            Issue.record("not changes"); return
        }
        #expect(list.more == 50 && list.truncated == 30)
        // The list ends on a file a session changed: some of the 20 cut there may be the session's; the 30 git left out
        // are nobody's.
        #expect(ChangeScopes.leftOut(list, scope: .session("s1")) == 20)
        #expect(ChangeScopes.leftOut(list, scope: .activity("a1")) == 20)
        #expect(ChangeScopes.leftOut(list, scope: .workspace("w1")) == 50)
        #expect(ChangeScopes.leftOut(list, scope: .project) == 50)
        // Ending on a hand edit, every file a session changed is listed.
        var handEnd = list
        handEnd.files.append(ChangedFile(key: "k2", repo: "r1", path: "b.ts", kind: .modified))
        #expect(ChangeScopes.leftOut(handEnd, scope: .session("s1")) == 0)
        #expect(ChangeScopes.leftOut(handEnd, scope: .project) == 50)
        // An older host's list, `truncated` absent: none.
        let olderJSON = #"{"t":"changes","rid":1,"project":"p1","repos":[],"files":[],"more":3}"#
        guard case .changes(_, let older) = try MessageCodingTests.decode(olderJSON) else {
            Issue.record("not changes"); return
        }
        #expect(older.truncated == 0)
    }

    @Test("a file or a kind this version can't read doesn't spoil the list")
    func lossyChanges() throws {
        let json = #"""
        {"t":"changes","rid":1,"project":"p1","repos":[],
         "files":[{"key":"k1","repo":"r1","path":"a.ts","kind":"T","by":[]},{"nonsense":true},
                  {"key":"k2","repo":"r1","path":"b.ts","kind":"A","by":[]}]}
        """#
        guard case .changes(_, let list) = try MessageCodingTests.decode(json) else { Issue.record("not changes"); return }
        #expect(list.files.map(\.key) == ["k1", "k2"])
        #expect(list.files[0].kind == .modified)
        #expect(list.more == 0)
    }

    @Test("a diff counts each line's numbers from where its hunk starts")
    func decodesDiff() throws {
        let json = #"""
        {"t":"diff","rid":9,"key":"k1","cut":true,
         "hunks":[{"old":10,"new":12,"lines":[" keep","-gone","-gone too","+new","+new too","+new three"," tail"]},
                  {"old":40,"new":45,"lines":["+","-"," "]}]}
        """#
        guard case .diff(let rid, let diff) = try MessageCodingTests.decode(json) else {
            Issue.record("not a diff"); return
        }
        #expect(rid == 9 && diff.key == "k1" && diff.cut && !diff.binary && !diff.large)
        let lines = diff.hunks[0].lines
        #expect(lines.map(\.kind) == [.context, .removed, .removed, .added, .added, .added, .context])
        #expect(lines.map(\.text) == ["keep", "gone", "gone too", "new", "new too", "new three", "tail"])
        #expect(lines.map(\.oldNumber) == [10, 11, 12, nil, nil, nil, 13])
        #expect(lines.map(\.newNumber) == [12, nil, nil, 13, 14, 15, 16])
        #expect(diff.hunks[0].old == 10 && diff.hunks[0].new == 12)
        // Blank lines are kept (the prefix is the whole line).
        #expect(diff.hunks[1].lines.map(\.text) == ["", "", ""])
        #expect(diff.hunks[1].lines.map(\.newNumber) == [45, nil, 46])
    }

    @Test("a line's sign is its first character, even before a combining mark, a joiner or a selector")
    func signByScalar() throws {
        // Each line's text starts with a scalar that joins the sign into one grapheme ("+́", "-‍", " ️").
        let json = #"""
        {"t":"diff","rid":1,"key":"k","hunks":[{"old":3,"new":3,"lines":["+\u0301x","-\u200dy"," \ufe0fz"]}]}
        """#
        guard case .diff(_, let diff) = try MessageCodingTests.decode(json) else { Issue.record("not a diff"); return }
        let lines = diff.hunks[0].lines
        #expect(lines.map(\.kind) == [.added, .removed, .context])
        #expect(lines.map(\.text) == ["\u{301}x", "\u{200D}y", "\u{FE0F}z"])
        #expect(lines.map(\.newNumber) == [3, nil, 4])
    }

    @Test("a binary and a large file come without hunks")
    func binaryAndLarge() throws {
        guard case .diff(_, let binary) = try MessageCodingTests.decode(#"{"t":"diff","rid":1,"key":"k","hunks":[],"binary":true}"#),
              case .diff(_, let large) = try MessageCodingTests.decode(#"{"t":"diff","rid":2,"key":"k","hunks":[],"large":true}"#)
        else { Issue.record("not diffs"); return }
        #expect(binary.binary && !binary.large && binary.hunks.isEmpty)
        #expect(large.large && !large.binary && !large.cut)
    }

    @Test("a state from an Atelier before changes decodes without them, and one with them carries the counts")
    func stateCounts() throws {
        let older = try MessageCodingTests.decode(#"""
        {"t":"state","projects":[{"id":"p1","name":"a","color":1,"open":true}],
         "sessions":[{"id":"s1","project":"p1","title":"t","claude":true,"state":"idle"}]}
        """#)
        guard case .state(let projects, let sessions, _, _) = older else { Issue.record("not a state"); return }
        #expect(projects[0].changes == nil && sessions[0].changes == nil)
        let newer = try MessageCodingTests.decode(#"""
        {"t":"state","projects":[{"id":"p1","name":"a","color":1,"open":true,
                                  "changes":{"files":5,"added":56,"removed":8}}],
         "sessions":[{"id":"s1","project":"p1","title":"t","claude":true,"state":"idle",
                      "changes":{"files":3,"added":52}}]}
        """#)
        guard case .state(let withProjects, let withSessions, _, _) = newer else { Issue.record("not a state"); return }
        #expect(withProjects[0].changes == ChangeCounts(files: 5, added: 56, removed: 8))
        #expect(withSessions[0].changes == ChangeCounts(files: 3, added: 52, removed: 0))
    }

    @Test("the two requests go out as changes and diff, naming the project and the key")
    func encodesRequests() throws {
        func object(_ message: DeviceMessage) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: message.encoded()) as? [String: Any])
        }
        let list = try object(.listChanges(rid: 3, project: "p1"))
        #expect(Set(list.keys) == ["t", "rid", "project"] && list["t"] as? String == "changes")
        let diff = try object(.readDiff(rid: 4, project: "p1", key: "abc"))
        #expect(Set(diff.keys) == ["t", "rid", "project", "key"] && diff["t"] as? String == "diff")
        #expect(diff["key"] as? String == "abc" && diff["rid"] as? Int == 4)
    }

    // MARK: Scopes

    static func layout(activities: Bool = true, active: String = "w-main",
                       members: [String: String] = [:]) -> Layout {
        Layout(workspaces: Layout.Workspaces(
            active: active, activities: activities,
            places: [Layout.Place(id: "w-main", name: "Main", color: 1),
                     Layout.Place(id: "w-side", name: "Sidebar v2", color: 4),
                     Layout.Place(id: "a-review", name: "Review", color: 7, parent: "w-side")],
            members: members))
    }

    static func session(_ id: String = "s1") -> Session {
        Session(id: id, project: "p1", title: "t", claude: true, state: .idle, createdAt: 0)
    }

    static func titles(_ choices: [ScopeChoice]) -> [String] { choices.map(\.title) }

    @Test("a session in an activity offers its activity and workspace by name, with Atelier's activities on")
    func offeredInActivity() {
        let choices = ChangeScopes.offered(
            session: Self.session(), layout: Self.layout(members: ["s1": "a-review"]),
            features: HostFeatures(activities: true))
        #expect(Self.titles(choices) == ["This session", "Review", "Sidebar v2", "Whole project"])
        #expect(choices.map(\.scope) == [.session("s1"), .activity("a-review"), .workspace("w-side"), .project])
    }

    @Test("a session in a workspace offers no activity")
    func offeredInWorkspace() {
        let choices = ChangeScopes.offered(
            session: Self.session(), layout: Self.layout(members: ["s1": "w-side"]),
            features: HostFeatures(activities: true))
        #expect(Self.titles(choices) == ["This session", "Sidebar v2", "Whole project"])
    }

    @Test("a session no place names sits in the place in front: no activity when that is a workspace")
    func offeredInNoPlace() {
        let choices = ChangeScopes.offered(session: Self.session(), layout: Self.layout(active: "w-main"),
                                           features: HostFeatures(activities: true))
        #expect(Self.titles(choices) == ["This session", "Main", "Whole project"])
        // The place in front being an activity, it is the session's.
        let inFront = ChangeScopes.offered(session: Self.session(), layout: Self.layout(active: "a-review"),
                                           features: HostFeatures(activities: true))
        #expect(Self.titles(inFront) == ["This session", "Review", "Sidebar v2", "Whole project"])
    }

    @Test("without the activities switch (or with activities hidden) no activity is offered")
    func offeredWithoutActivities() {
        let layout = Self.layout(members: ["s1": "a-review"])
        #expect(Self.titles(ChangeScopes.offered(session: Self.session(), layout: layout,
                                                 features: HostFeatures(activities: false)))
                == ["This session", "Sidebar v2", "Whole project"])
        #expect(Self.titles(ChangeScopes.offered(session: Self.session(), layout: layout, features: nil))
                == ["This session", "Sidebar v2", "Whole project"])
        let hidden = Self.layout(activities: false, members: ["s1": "a-review"])
        #expect(Self.titles(ChangeScopes.offered(session: Self.session(), layout: hidden,
                                                 features: HostFeatures(activities: true)))
                == ["This session", "Sidebar v2", "Whole project"])
    }

    @Test("a project without workspaces offers this session and the whole project only")
    func offeredWithoutWorkspaces() {
        for layout in [nil, Layout()] {
            #expect(Self.titles(ChangeScopes.offered(session: Self.session(), layout: layout,
                                                     features: HostFeatures(workspacesEverywhere: true,
                                                                            activities: true)))
                    == ["This session", "Whole project"])
        }
    }

    static func file(_ key: String, by: [ChangeAuthor] = []) -> ChangedFile {
        ChangedFile(key: key, repo: "r", path: "\(key).ts", kind: .modified, by: by)
    }

    static func author(_ id: String, unsure: Bool = false) -> ChangeAuthor {
        ChangeAuthor(id: id, color: "#A78BFA", title: id, unsure: unsure)
    }

    static let list = ChangeList(project: "p1", repos: [], files: [
        file("both", by: [author("s1"), author("s2", unsure: true)]),
        file("s1only", by: [author("s1")]),
        file("s2only", by: [author("s2")]),
        file("s3only", by: [author("s3")]),
        file("s4only", by: [author("s4")]),
        file("hand"),
    ])

    static func keys(_ files: [ChangedFile]) -> [String] { files.map(\.key) }

    @Test("the session scope lists the files it is named on, sure or not; the whole project lists every one")
    func sessionAndProjectScopes() {
        let layout = Self.layout()
        #expect(Self.keys(ChangeScopes.files(Self.list, scope: .session("s2"), layout: layout, liveSessions: []))
                == ["both", "s2only"])
        #expect(Self.keys(ChangeScopes.files(Self.list, scope: .session("s9"), layout: layout, liveSessions: [])) == [])
        #expect(Self.keys(ChangeScopes.files(Self.list, scope: .project, layout: layout, liveSessions: []))
                == ["both", "s1only", "s2only", "s3only", "s4only", "hand"])
    }

    @Test("a shared folder's unsure candidate sees the file in its own scope, and so does the other session")
    func unsureCandidates() {
        // s2 only ran Bash in a folder s1 works in: the file lists, marked unsure, under both.
        let shared = ChangeList(project: "p1", files: [Self.file("shared", by: [Self.author("s1"),
                                                                              Self.author("s2", unsure: true)])])
        for id in ["s1", "s2"] {
            let files = ChangeScopes.files(shared, scope: .session(id), layout: nil, liveSessions: [])
            #expect(Self.keys(files) == ["shared"])
        }
        #expect(ChangeScopes.files(shared, scope: .session("s2"), layout: nil, liveSessions: []).first?.by.last?.unsure
                == true)
    }

    @Test("the activity scope lists a file any session of that activity is named on; the place in front takes live ones")
    func activityScope() {
        let layout = Self.layout(active: "w-main", members: ["s1": "a-review", "s2": "w-side", "s3": "a-review",
                                                              "s4": "gone"])
        let files = ChangeScopes.files(Self.list, scope: .activity("a-review"), layout: layout, liveSessions: ["s4"])
        #expect(Self.keys(files) == ["both", "s1only", "s3only"])
        // A session no place names counts in the place in front, only while it is live.
        let inFront = Self.layout(active: "a-review", members: ["s1": "w-main"])
        #expect(Self.keys(ChangeScopes.files(Self.list, scope: .activity("a-review"), layout: inFront,
                                             liveSessions: ["s3", "s4"])) == ["s3only", "s4only"])
        #expect(Self.keys(ChangeScopes.files(Self.list, scope: .activity("a-review"), layout: inFront,
                                             liveSessions: [])) == [])
        // Nothing to place anyone in.
        #expect(Self.keys(ChangeScopes.files(Self.list, scope: .activity("a-review"), layout: nil,
                                             liveSessions: ["s1"])) == [])
    }

    @Test("the workspace scope drops only the files whose every session is placed in another workspace")
    func workspaceScope() {
        // s1 in the Review activity of w-side, s2 and s4 in w-main, s3 nowhere and not live.
        let layout = Self.layout(active: "w-main", members: ["s1": "a-review", "s2": "w-main", "s4": "w-main"])
        let files = ChangeScopes.files(Self.list, scope: .workspace("w-side"), layout: layout, liveSessions: [])
        // both: s1 is in w-side. s2only, s4only: only w-main's. s3only: unplaced, kept. hand edit: kept.
        #expect(Self.keys(files) == ["both", "s1only", "s3only", "hand"])
        let main = ChangeScopes.files(Self.list, scope: .workspace("w-main"), layout: layout, liveSessions: [])
        #expect(Self.keys(main) == ["both", "s2only", "s3only", "s4only", "hand"])
        // A live session no place names yet is no other workspace's: its file stays, as on the computer.
        let live = ChangeScopes.files(Self.list, scope: .workspace("w-side"), layout: layout, liveSessions: ["s3"])
        #expect(Self.keys(live) == ["both", "s1only", "s3only", "hand"])
    }

    // MARK: The fake host

    @Test("the fake world's counts add up its files: this session 3, the project 7")
    func fakeWorld() async throws {
        let (_, connection) = try await FakeHostTests.online()
        let refactor = try #require(FakeHostTests.session(connection, "s-refactor"))
        let project = try #require(connection.projects.first { $0.id == "p-aurora" })
        #expect(refactor.changes?.files == 3 && project.changes?.files == 7)
        #expect(FakeHostTests.session(connection, "s-tests")?.changes?.files == 1)
        // Docs pass (in To review) wrote docs/guide.md.
        #expect(FakeHostTests.session(connection, "s-docs")?.changes == ChangeCounts(files: 1, added: 9, removed: 0))
        #expect(FakeHostTests.session(connection, "s-polish")?.changes == nil)
        // A session's counts add up only the files its own name is on.
        for session in connection.sessions {
            let named = FakeChanges.files.filter { $0.by.contains { $0.id == session.id } }
            #expect(session.changes == (named.isEmpty ? nil : FakeChanges.counts(named)), "\(session.id)")
        }
        #expect(connection.projects.first { $0.id == "p-relay" }?.changes == nil)
        #expect(FakeChanges.files.allSatisfy { $0.key.utf16.count == 22 })
        #expect(FakeChanges.worktree.id.count == 16 && FakeChanges.main.id.count == 16)
        #expect(refactor.changes == FakeChanges.counts(FakeChanges.files.filter { $0.by.first?.id == "s-refactor" }))
        #expect(project.changes == FakeChanges.counts(FakeChanges.files))
    }

    @Test("changes and diff round-trip against the fake host")
    func connectionRoundTrip() async throws {
        let (host, connection) = try await FakeHostTests.online()
        let list = try await connection.changes(in: "p-aurora")
        #expect(list.files.count == 7 && list.repos.count == 2 && list.more == 0)
        // As the computer sends them: those with authors first, then the hand edits, each by repository then path.
        #expect(list.files.map(\.path) == ["assets/logo.png", "src/auth/refresh.ts", "src/auth/session.ts",
                                           "dist/bundle.min.js", "docs/guide.md", "TODO.md", "README.md"])
        #expect(list.files.last?.by.isEmpty == true)
        #expect(list.repo(of: list.files[0])?.worktree == true)
        let session = try #require(list.files.first { $0.path == "src/auth/session.ts" })
        let diff = try await connection.diff(in: "p-aurora", key: session.key)
        #expect(diff.key == session.key && !diff.binary && !diff.large)
        #expect(diff.hunks.count == 2)
        #expect(diff.hunks[0].lines.contains { $0.kind == .removed } && diff.hunks[0].lines.contains { $0.kind == .added })
        #expect(diff.hunks[0].lines.first == DiffLine(kind: .context,
                                                      text: "export async function currentSession(store: TokenStore): Promise<Session | null> {",
                                                      oldNumber: 21, newNumber: 21))
        let added = list.files.first { $0.kind == .added }
        let fresh = try await connection.diff(in: "p-aurora", key: try #require(added).key)
        #expect(fresh.hunks.flatMap(\.lines).allSatisfy { $0.kind == .added })
        #expect(try await connection.diff(in: "p-aurora", key: FakeChanges.logoPNG).binary)
        #expect(try await connection.diff(in: "p-aurora", key: FakeChanges.bundleJS).large)
        await #expect(throws: RequestError.host(code: .notFound, message: "That file is no longer changed.")) {
            try await connection.diff(in: "p-aurora", key: "AAAAAAAAAAAAAAAAAAAAAA")
        }
        #expect(host.log.counts["changes"] == 1 && host.log.counts["diff"] == 5)
    }

    @Test("a project without an open window is refused with the words that say to open it")
    func closedWindowRefused() async throws {
        let (_, connection) = try await FakeHostTests.online { $0.changesClosed = true }
        await #expect(throws: RequestError.host(code: .invalid, message: FakeHost.changesClosedMessage)) {
            try await connection.changes(in: "p-aurora")
        }
        let (_, closed) = try await FakeHostTests.online()
        await #expect(throws: RequestError.host(code: .invalid, message: FakeHost.changesClosedMessage)) {
            try await closed.changes(in: "p-design")
        }
    }

    @Test("an Atelier before changes sends no counts, and is told so only at or before its last version")
    func predates() async throws {
        let (_, older) = try await FakeHostTests.online { $0.changes = false; $0.atelierVersion = "0.2.0-beta.37" }
        #expect(older.predatesChanges)
        #expect(older.projects.allSatisfy { $0.changes == nil } && older.sessions.allSatisfy { $0.changes == nil })
        let (_, newer) = try await FakeHostTests.online { $0.changes = false; $0.atelierVersion = "0.2.0-beta.38" }
        #expect(!newer.predatesChanges)
        let (_, current) = try await FakeHostTests.online()
        #expect(!current.predatesChanges)
        // An old version that does send counts has the feature.
        let (_, early) = try await FakeHostTests.online { $0.atelierVersion = "0.2.0-beta.30" }
        #expect(!early.predatesChanges)
    }

    // MARK: ChangesModel

    @Test("opening starts on This session; the list loads, and the scopes narrow or widen it")
    func modelScopes() async throws {
        let (_, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        #expect(model.state == .loading && model.scope == .session("s-refactor"))
        await model.load()
        guard case .loaded(let list) = model.state else { Issue.record("not loaded: \(model.state)"); return }
        #expect(list.files.count == 7)
        #expect(model.files.map(\.path) == ["assets/logo.png", "src/auth/refresh.ts", "src/auth/session.ts"])
        #expect(model.choices.map(\.title) == ["This session", "Sidebar v2", "Whole project"])
        model.scope = .project
        #expect(model.files.count == 7)
        model.scope = .workspace("w-sidebar")
        #expect(model.files.count == 6)
        // Snapshot tests for rows is in the Review activity: its own scope lists the bundle.
        let tests = ChangesModel(connection: connection, project: "p-aurora", session: "s-tests")
        await tests.load()
        #expect(tests.choices.map(\.title) == ["This session", "Review", "Sidebar v2", "Whole project"])
        tests.scope = .activity("a-review")
        #expect(tests.files.map(\.path) == ["dist/bundle.min.js"])
    }

    @Test("the files come by repository, in the order the list shows them, and so do previous and next")
    func filesInTheListsOrder() async throws {
        let (_, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        await model.load()
        model.scope = .project
        // The worktree's hand edit (TODO.md) comes after the main checkout's authored files on the wire; on screen it
        // is in its repository's section, so it comes right after session.ts.
        #expect(model.groups.map { $0.repo?.name } == ["sidebar-v2", "aurora-web"])
        #expect(model.groups.map { $0.files.map(\.path) } == [
            ["assets/logo.png", "src/auth/refresh.ts", "src/auth/session.ts", "TODO.md"],
            ["dist/bundle.min.js", "docs/guide.md", "README.md"],
        ])
        #expect(model.files.map(\.path) == model.groups.flatMap { $0.files.map(\.path) })
        model.scope = .session("s-refactor")
        #expect(model.groups.count == 1 && model.files.map(\.path) == ["assets/logo.png", "src/auth/refresh.ts",
                                                                       "src/auth/session.ts"])
    }

    @Test("a closed window says so, never an empty list")
    func modelClosedWindow() async throws {
        let (_, connection) = try await FakeHostTests.online { $0.changesClosed = true }
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        await model.load()
        #expect(model.state == .closedWindow && model.files.isEmpty)
    }

    @Test("an older Atelier is told to update without asking it anything")
    func modelNeedsUpdateWithoutAsking() async throws {
        let (host, connection) = try await FakeHostTests.online { $0.changes = false; $0.atelierVersion = "0.2.0-beta.37" }
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        await model.load()
        #expect(model.state == .needsUpdate)
        #expect(host.log.counts["changes"] == nil)
    }

    @Test("a newer version that refuses the request as not understood is told to update too")
    func modelNeedsUpdateByRefusal() async throws {
        let (host, connection) = try await FakeHostTests.online { $0.changes = false; $0.atelierVersion = "0.2.0-beta.38" }
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        await model.load()
        #expect(model.state == .needsUpdate)
        #expect(host.log.counts["changes"] == 1)
    }

    @Test("a file's diff: its hunks, or why there are none")
    func modelDiffs() async throws {
        let (_, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        guard case .loaded(let diff) = await model.diff(FakeChanges.sessionTS) else { Issue.record("no diff"); return }
        #expect(diff.hunks.count == 2)
        #expect(await model.diff("AAAAAAAAAAAAAAAAAAAAAA") == .noLongerChanged)
        guard case .loaded(let binary) = await model.diff(FakeChanges.logoPNG) else { Issue.record("no diff"); return }
        #expect(binary.binary)
        let (_, closedConnection) = try await FakeHostTests.online { $0.changesClosed = true }
        let closed = ChangesModel(connection: closedConnection, project: "p-aurora", session: "s-refactor")
        #expect(await closed.diff(FakeChanges.sessionTS) == .closedWindow)
    }

    /// Quick waits, so the tests of what the model reads by itself don't wait seconds.
    static let quick = ChangesModel.Timing(followSpacing: .milliseconds(250), busyRetry: .milliseconds(100),
                                           readingRetry: .milliseconds(40), readingTries: 4)

    @Test("the list is read again when the session's or the project's counts change, not when the state repeats")
    func modelFollowsCounts() async throws {
        let (host, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor",
                                 timing: Self.quick)
        await model.load()
        let following = Task { await model.follow() }
        defer { following.cancel() }
        #expect(await eventually { model.followWaits == 1 })
        // The same counts again: the model looks, and reads nothing.
        host.update("s-docs") { $0.unread = false }
        #expect(await eventually { model.followWaits == 2 })
        #expect(host.log.counts["changes"] == 1)
        // A new count on the session.
        host.update("s-refactor") { $0.changes = ChangeCounts(files: 4, added: 60, removed: 6) }
        #expect(await eventually { host.log.counts["changes"] == 2 })
    }

    @Test("a burst of count changes reads the list a few times, spaced, the last read after the last change")
    func followSpacesItsReads() async throws {
        let (host, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor",
                                 timing: Self.quick)
        let started = ContinuousClock.now
        await model.load()
        let following = Task { await model.follow() }
        defer { following.cancel() }
        #expect(await eventually { model.followWaits == 1 })
        // Thirty edits over about 600 ms, as two or three sessions at work make them: each changes the counts.
        for n in 1...30 {
            host.update("s-refactor") { $0.changes = ChangeCounts(files: 3, added: 52 + n, removed: 6) }
            try await Task.sleep(for: .milliseconds(20))
        }
        let last = host.stateVersion
        // The last change is read, after it went out.
        #expect(await eventually { host.changesAskedAt.last == last })
        // One read at once, then at most one every 250 ms, and the last: far from one per edit. A loaded machine
        // stretches the burst, and with it the reads the spacing allows: the bound follows the time that passed.
        let elapsed = ContinuousClock.now - started
        let reads = host.log.counts["changes"] ?? 0
        let allowed = Int(elapsed / .milliseconds(250)) + 2
        #expect(reads >= 3 && reads <= allowed, "\(reads) reads in \(elapsed), at most \(allowed)")
        #expect(await eventually { model.followWaits >= 2 })
        guard case .loaded = model.state else { Issue.record("not loaded: \(model.state)"); return }
    }

    @Test("a read the computer refuses as too many is tried once more after a while, then left to the next change")
    func followRetriesABusyReadOnce() async throws {
        let (host, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor",
                                 timing: Self.quick)
        await model.load()
        guard case .loaded(let list) = model.state else { Issue.record("not loaded: \(model.state)"); return }
        let following = Task { await model.follow() }
        defer { following.cancel() }
        #expect(await eventually { model.followWaits == 1 })
        host.options.changesBusy = 1
        host.update("s-refactor") { $0.changes = ChangeCounts(files: 4, added: 60, removed: 6) }
        // Refused, then read again once the while is over: the list stays meanwhile.
        #expect(await eventually { host.log.counts["changes"] == 3 })
        #expect(host.options.changesBusy == 0 && model.state == .loaded(list))
        // Refused twice: one retry only, then nothing until the counts change again.
        host.options.changesBusy = 5
        host.update("s-refactor") { $0.changes = ChangeCounts(files: 5, added: 70, removed: 6) }
        #expect(await eventually { host.log.counts["changes"] == 5 })
        #expect(await eventually { model.followWaits >= 3 })
        try await Task.sleep(for: .milliseconds(400))
        #expect(host.log.counts["changes"] == 5)
    }

    @Test("the fake computer goes away and comes back on its signal: offline, then online with its state, answering")
    func fakeComputerAwayAndBack() async throws {
        let signal = "dev.useatelier.ios.tests.away.\(UUID().uuidString)"
        let (host, connection) = try await FakeHostTests.online { $0.awaySignal = signal }
        notify_post(signal)
        #expect(await eventually { connection.status == .waitingForComputer })
        await #expect(throws: RequestError.self) { try await connection.changes(in: "p-aurora") }
        notify_post(signal)
        #expect(await eventually { connection.status == .online })
        #expect(try await connection.changes(in: "p-aurora").files.count == 7)
        #expect(host.log.counts["changes"] == 1)
    }

    // MARK: A window that just opened

    @Test("while the computer still reads a window just opened, the sheet shows it reading and asks again")
    func loadWaitsWhileTheComputerReads() async throws {
        let (host, connection) = try await FakeHostTests.online { $0.changesReading = 2 }
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor",
                                 timing: Self.quick)
        let loading = Task { await model.load() }
        // Never an empty list nor a failure: reading, then the list.
        #expect(await eventually { model.state == .reading })
        #expect(await loading.value == nil)
        guard case .loaded(let list) = model.state else { Issue.record("not loaded: \(model.state)"); return }
        #expect(list.files.count == 7)
        #expect(host.log.counts["changes"] == 3)
    }

    @Test("a file asked while the computer still reads is read once it has, never \"no longer changed\"")
    func diffWaitsWhileTheComputerReads() async throws {
        let (host, connection) = try await FakeHostTests.online { $0.changesReading = 2 }
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor",
                                 timing: Self.quick)
        guard case .loaded(let diff) = await model.diff(FakeChanges.sessionTS) else { Issue.record("no diff"); return }
        #expect(diff.hunks.count == 2)
        #expect(host.log.counts["diff"] == 3)
    }

    @Test("a list on screen stays while the computer reads again; reading too long is a failure with Try Again")
    func readingKeepsTheListAndGivesUp() async throws {
        let (host, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor",
                                 timing: Self.quick)
        await model.load()
        guard case .loaded(let list) = model.state else { Issue.record("not loaded: \(model.state)"); return }
        // Atelier relaunched with the sheet up: the list stays while it reads.
        host.options.changesReading = 2
        let again = Task { await model.load() }
        #expect(await eventually { host.log.counts["changes"] == 2 })
        #expect(model.state == .loaded(list))
        #expect(await again.value == nil)
        #expect(model.state == .loaded(list) && host.log.counts["changes"] == 4)
        // Still reading after every try: said so, with the computer's words.
        host.options.changesReading = 100
        let fresh = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor",
                                 timing: Self.quick)
        await fresh.load()
        #expect(fresh.state == .failed(FakeHost.changesReadingMessage))
        #expect(await fresh.diff(FakeChanges.sessionTS) == .failed(FakeHost.changesReadingMessage))
    }

    @Test("a cancelled follow returns at once and reads nothing more")
    func followStopsWhenCancelled() async throws {
        let (host, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        await model.load()
        var returned = false
        let following = Task {
            await model.follow()
            returned = true
        }
        try await Task.sleep(for: .milliseconds(50))
        following.cancel()
        #expect(await eventually { returned })
        let reads = host.log.counts["changes"]
        host.update("s-refactor") { $0.changes = ChangeCounts(files: 9, added: 1, removed: 1) }
        try await Task.sleep(for: .milliseconds(150))
        #expect(host.log.counts["changes"] == reads)
    }

    @Test("a count that changes while the list is being read is read again afterwards")
    func followSeesAChangeDuringALoad() async throws {
        let (host, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        await model.load()
        host.options.changesLag = .milliseconds(300)
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await Task.sleep(for: .milliseconds(50))
        host.update("s-refactor") { $0.changes = ChangeCounts(files: 4, added: 60, removed: 6) }
        #expect(await eventually { host.log.counts["changes"] == 2 })
        // The request is out and unanswered: the next count lands in the middle of the read.
        host.update("s-refactor") { $0.changes = ChangeCounts(files: 5, added: 70, removed: 6) }
        #expect(await eventually(timeout: .seconds(5)) { host.log.counts["changes"] == 3 })
    }

    @Test("a loaded list turns to the closed-window state when the next read is refused for it")
    func loadedThenClosed() async throws {
        let (host, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        await model.load()
        guard case .loaded = model.state else { Issue.record("not loaded: \(model.state)"); return }
        host.options.changesClosed = true
        await model.load()
        #expect(model.state == .closedWindow && model.files.isEmpty)
    }

    @Test("a read that fails for another reason keeps the list on screen, and shows the failure when there is none")
    func transientFailure() async throws {
        let (host, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        await model.load()
        guard case .loaded(let list) = model.state else { Issue.record("not loaded: \(model.state)"); return }
        host.options.changesFail = true
        await model.load()
        #expect(model.state == .loaded(list))
        let fresh = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        await fresh.load()
        #expect(fresh.state == .failed("The changes couldn't be read."))
    }

    @Test("a read failing while a list shows says why, the list staying; a good read or a shown failure says nothing")
    func reloadFailureIsTold() async throws {
        let (host, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        #expect(await model.load() == nil)
        guard case .loaded(let list) = model.state else { Issue.record("not loaded: \(model.state)"); return }
        host.options.changesFail = true
        #expect(await model.load() == "The changes couldn't be read.")
        #expect(model.state == .loaded(list))
        host.options.changesFail = false
        #expect(await model.load() == nil)
        // Nothing listed yet: the failure is what the screen shows, nothing more to say.
        host.options.changesFail = true
        let fresh = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        #expect(await fresh.load() == nil)
        #expect(fresh.state == .failed("The changes couldn't be read."))
    }

    @Test("an older read answered after a newer one never replaces it")
    func olderAnswerLast() async throws {
        let (host, connection) = try await FakeHostTests.online()
        let model = ChangesModel(connection: connection, project: "p-aurora", session: "s-refactor")
        host.options.changesLag = .milliseconds(400)
        let slow = Task { await model.load() }
        #expect(await eventually { host.log.counts["changes"] == 1 })
        // The window closes meanwhile: the second read is refused at once, before the first one's answer comes.
        host.options.changesLag = .zero
        host.options.changesClosed = true
        await model.load()
        #expect(model.state == .closedWindow)
        _ = await slow.value
        #expect(model.state == .closedWindow)
    }
}
