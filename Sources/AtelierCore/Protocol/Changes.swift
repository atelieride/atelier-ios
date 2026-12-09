import Foundation

/// How much a project or a session changed in the files git reports (protocol §6.1 `Changes`): the counts `state`
/// carries on `Project.changes` and `Session.changes`. Files git has no counts for add 0.
public struct ChangeCounts: Codable, Sendable, Hashable {
    public var files: Int
    public var added: Int
    public var removed: Int

    public init(files: Int, added: Int, removed: Int) {
        self.files = files
        self.added = added
        self.removed = removed
    }

    private enum CodingKeys: String, CodingKey { case files, added, removed }

    /// `added` or `removed` missing count as 0.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        files = try c.decode(Int.self, forKey: .files)
        added = (try? c.decodeIfPresent(Int.self, forKey: .added)) ?? 0
        removed = (try? c.decodeIfPresent(Int.self, forKey: .removed)) ?? 0
    }
}

/// A git repository (or linked worktree) some changed files belong to.
public struct ChangeRepo: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var branch: String?
    /// A linked worktree rather than a main checkout.
    public var worktree: Bool

    public init(id: String, name: String, branch: String? = nil, worktree: Bool = false) {
        self.id = id
        self.name = name
        self.branch = branch
        self.worktree = worktree
    }

    private enum CodingKeys: String, CodingKey { case id, name, branch, worktree }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        branch = (try? c.decodeIfPresent(String.self, forKey: .branch)).flatMap { $0.isEmpty ? nil : $0 }
        worktree = (try? c.decodeIfPresent(Bool.self, forKey: .worktree)) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(branch, forKey: .branch)
        if worktree { try c.encode(true, forKey: .worktree) }
    }
}

/// What git says happened to a file.
public enum ChangeKind: String, Codable, Sendable, Hashable {
    case modified = "M"
    case added = "A"
    case deleted = "D"
    case renamed = "R"
    case conflicted = "U"
    case untracked = "?"
}

/// A Claude session that touched a changed file: the colored avatar next to it.
public struct ChangeAuthor: Codable, Sendable, Hashable, Identifiable {
    /// The session's terminal id.
    public var id: String
    /// `#RRGGBB`.
    public var color: String
    public var title: String
    /// Every sign that this session changed the file is a guess (a shared folder, a command that may have written).
    public var unsure: Bool

    public init(id: String, color: String, title: String, unsure: Bool = false) {
        self.id = id
        self.color = color
        self.title = title
        self.unsure = unsure
    }

    private enum CodingKeys: String, CodingKey { case id, color, title, unsure }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        // A color this version can't read is still an author: the row falls back to a neutral avatar.
        color = (try? c.decodeIfPresent(String.self, forKey: .color)) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        unsure = (try? c.decodeIfPresent(Bool.self, forKey: .unsure)) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(color, forKey: .color)
        try c.encode(title, forKey: .title)
        if unsure { try c.encode(true, forKey: .unsure) }
    }
}

/// One changed file. The device never sends a path: it names a file by the computer's opaque `key`.
public struct ChangedFile: Codable, Sendable, Hashable, Identifiable {
    public var key: String
    public var repo: String
    /// Relative to the repository, with `/` separators.
    public var path: String
    /// The old path of a rename.
    public var from: String?
    public var kind: ChangeKind
    /// git's counts; nil for a file it has none for (binary, untracked).
    public var added: Int?
    public var removed: Int?
    /// The sessions that changed it, in the order Atelier keeps them; empty for a hand edit.
    public var by: [ChangeAuthor]

    public var id: String { key }

    public init(key: String, repo: String, path: String, from: String? = nil, kind: ChangeKind, added: Int? = nil,
                removed: Int? = nil, by: [ChangeAuthor] = []) {
        self.key = key
        self.repo = repo
        self.path = path
        self.from = from
        self.kind = kind
        self.added = added
        self.removed = removed
        self.by = by
    }

    /// The last path component.
    public var name: String { path.split(separator: "/").last.map(String.init) ?? path }

    /// The folders before the name, with a trailing `/`; empty for a file at the repository's root.
    public var folder: String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[...slash])
    }

    private enum CodingKeys: String, CodingKey { case key, repo, path, from, kind, added, removed, by }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        repo = try c.decode(String.self, forKey: .repo)
        path = try c.decode(String.self, forKey: .path)
        from = (try? c.decodeIfPresent(String.self, forKey: .from)).flatMap { $0.isEmpty ? nil : $0 }
        // A kind this version doesn't know still lists the file, as modified.
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)).flatMap(ChangeKind.init(rawValue:)) ?? .modified
        added = try? c.decodeIfPresent(Int.self, forKey: .added)
        removed = try? c.decodeIfPresent(Int.self, forKey: .removed)
        by = (try? c.decodeIfPresent(Lossy<ChangeAuthor>.self, forKey: .by))?.items ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encode(repo, forKey: .repo)
        try c.encode(path, forKey: .path)
        try c.encodeIfPresent(from, forKey: .from)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(added, forKey: .added)
        try c.encodeIfPresent(removed, forKey: .removed)
        try c.encode(by, forKey: .by)
    }
}

/// A project's changed files, answering `changes` (protocol §6.1): at most 500, the ones with authors first.
public struct ChangeList: Sendable, Equatable, Decodable {
    public var project: String
    public var repos: [ChangeRepo]
    public var files: [ChangedFile]
    /// How many files the computer left out of `files`.
    public var more: Int
    /// How many of those git's status itself left out (past its limit: thousands of untracked files): no session is
    /// known to have made them.
    public var truncated: Int

    public init(project: String, repos: [ChangeRepo] = [], files: [ChangedFile] = [], more: Int = 0,
                truncated: Int = 0) {
        self.project = project
        self.repos = repos
        self.files = files
        self.more = more
        self.truncated = truncated
    }

    private enum CodingKeys: String, CodingKey { case project, repos, files, more, truncated }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        project = try c.decode(String.self, forKey: .project)
        repos = (try? c.decodeIfPresent(Lossy<ChangeRepo>.self, forKey: .repos))?.items ?? []
        files = (try? c.decodeIfPresent(Lossy<ChangedFile>.self, forKey: .files))?.items ?? []
        more = max((try? c.decodeIfPresent(Int.self, forKey: .more)) ?? 0, 0)
        truncated = min(max((try? c.decodeIfPresent(Int.self, forKey: .truncated)) ?? 0, 0), more)
    }

    /// The repository a file belongs to.
    public func repo(of file: ChangedFile) -> ChangeRepo? {
        repos.first { $0.id == file.repo }
    }
}

/// A repository's files among those a scope lists, in the list's order.
public struct ChangeGroup: Sendable, Equatable, Identifiable {
    public var repo: ChangeRepo?
    public var files: [ChangedFile]
    public var id: String { repo?.id ?? files.first?.repo ?? "" }

    public init(repo: ChangeRepo?, files: [ChangedFile]) {
        self.repo = repo
        self.files = files
    }

    /// `files` by repository, the repositories in the order their first file comes.
    public static func of(_ files: [ChangedFile], in list: ChangeList) -> [ChangeGroup] {
        var groups: [ChangeGroup] = []
        for file in files {
            if let index = groups.firstIndex(where: { $0.id == file.repo }) {
                groups[index].files.append(file)
            } else {
                groups.append(ChangeGroup(repo: list.repo(of: file), files: [file]))
            }
        }
        return groups
    }
}

/// One line of a diff.
public struct DiffLine: Sendable, Hashable {
    public enum Kind: Sendable, Hashable { case context, added, removed }

    public var kind: Kind
    public var text: String
    /// The line's number in the old file (context and removed lines) and in the new one (context and added lines).
    public var oldNumber: Int?
    public var newNumber: Int?

    public init(kind: Kind, text: String, oldNumber: Int? = nil, newNumber: Int? = nil) {
        self.kind = kind
        self.text = text
        self.oldNumber = oldNumber
        self.newNumber = newNumber
    }
}

/// A run of changed lines with the lines around it.
public struct DiffHunk: Sendable, Hashable {
    /// The first old and new line numbers.
    public var old: Int
    public var new: Int
    public var lines: [DiffLine]

    public init(old: Int, new: Int, lines: [DiffLine]) {
        self.old = old
        self.new = new
        self.lines = lines
    }
}

/// One file's diff against the last commit, answering `diff` (protocol §6.1).
public struct FileDiff: Sendable, Equatable, Decodable {
    public var key: String
    public var hunks: [DiffHunk]
    /// Not text (or a link): nothing is shown of it.
    public var binary: Bool
    /// Too large for the computer to diff: no hunks.
    public var large: Bool
    /// More lines than the computer sends: the hunks stop early.
    public var cut: Bool

    public init(key: String, hunks: [DiffHunk] = [], binary: Bool = false, large: Bool = false, cut: Bool = false) {
        self.key = key
        self.hunks = hunks
        self.binary = binary
        self.large = large
        self.cut = cut
    }

    private enum CodingKeys: String, CodingKey { case key, hunks, binary, large, cut }

    private struct WireHunk: Decodable {
        var old: Int
        var new: Int
        var lines: [String]

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            old = (try? c.decodeIfPresent(Int.self, forKey: .old)) ?? 1
            new = (try? c.decodeIfPresent(Int.self, forKey: .new)) ?? 1
            lines = (try? c.decodeIfPresent([String].self, forKey: .lines)) ?? []
        }

        private enum CodingKeys: String, CodingKey { case old, new, lines }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        binary = (try? c.decodeIfPresent(Bool.self, forKey: .binary)) ?? false
        large = (try? c.decodeIfPresent(Bool.self, forKey: .large)) ?? false
        cut = (try? c.decodeIfPresent(Bool.self, forKey: .cut)) ?? false
        hunks = ((try? c.decodeIfPresent(Lossy<WireHunk>.self, forKey: .hunks))?.items ?? []).map(Self.hunk)
    }

    /// A hunk's lines with their numbers counted from where it starts: each line's first character says whether it is
    /// context (both files), removed (the old one) or added (the new one). That character is the line's first scalar:
    /// a text starting with a combining mark, a joiner or a variation selector makes one grapheme with it, which would
    /// hide the sign and take that mark with it.
    private static func hunk(_ wire: WireHunk) -> DiffHunk {
        var old = wire.old, new = wire.new
        let lines: [DiffLine] = wire.lines.map { raw in
            let text = String(raw.unicodeScalars.dropFirst())
            switch raw.unicodeScalars.first {
            case "+":
                defer { new += 1 }
                return DiffLine(kind: .added, text: text, newNumber: new)
            case "-":
                defer { old += 1 }
                return DiffLine(kind: .removed, text: text, oldNumber: old)
            default:
                defer { old += 1; new += 1 }
                return DiffLine(kind: .context, text: text, oldNumber: old, newNumber: new)
            }
        }
        return DiffHunk(old: wire.old, new: wire.new, lines: lines)
    }
}
