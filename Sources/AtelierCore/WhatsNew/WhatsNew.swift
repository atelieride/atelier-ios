import Foundation

/// "What's new": CHANGELOG.md's sections, one per TestFlight build, and which of them to show after an update. Pure:
/// the app reads the file from its bundle and draws the notes.
public enum WhatsNew {
    /// Builds shown in the sheet at most; older ones are left out.
    public static let maxShown = 6

    /// One build's notes.
    public struct Release: Equatable, Sendable, Identifiable {
        public var build: Int
        public var items: [Item]
        public var id: Int { build }

        public init(build: Int, items: [Item]) {
            self.build = build
            self.items = items
        }
    }

    /// One change: its text (inline Markdown, `**bold**` and `` `code` ``), and the Atelier the computer needs for it,
    /// when its computer side came after an Atelier release (`[Atelier > 0.2.0-beta.36]` before the text).
    public struct Item: Equatable, Sendable {
        public var text: String
        /// The computer needs an Atelier newer than this version.
        public var needsAtelierAfter: String?

        public init(text: String, needsAtelierAfter: String? = nil) {
            self.text = text
            self.needsAtelierAfter = needsAtelierAfter
        }

        /// Whether the computer's Atelier `version` has what this change needs: nil while it isn't known (no computer
        /// has welcomed this launch yet).
        public func isMet(by version: String?) -> Bool? {
            guard let needed = needsAtelierAfter else { return true }
            guard let version else { return nil }
            return AtelierVersion.compare(version, needed) == .orderedDescending
        }
    }

    /// Every `## <build>` section, in file order. A bullet's indented lines belong to it (the file wraps at 120
    /// columns); text outside bullets, and headings that aren't build numbers, are left out.
    public static func releases(in markdown: String) -> [Release] {
        var out: [Release] = []
        var current: Release?
        var lines: [String] = []
        func endItem() {
            guard !lines.isEmpty else { return }
            current?.items.append(item(lines.joined(separator: " ")))
            lines = []
        }
        func endRelease() {
            endItem()
            if let current { out.append(current) }
            current = nil
        }
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if raw.hasPrefix("#") {
                endRelease()
                if raw.hasPrefix("## "), let build = Int(line.dropFirst(3).trimmingCharacters(in: .whitespaces)) {
                    current = Release(build: build, items: [])
                }
            } else if current != nil, line.hasPrefix("- ") || line.hasPrefix("* ") {
                endItem()
                lines = [String(line.dropFirst(2))]
            } else if !lines.isEmpty, !line.isEmpty, raw.first?.isWhitespace == true {
                lines.append(line)
            } else {
                endItem()
            }
        }
        endRelease()
        return out
    }

    /// A bullet's text, its leading `[Atelier > <version>]` taken apart.
    private static func item(_ text: String) -> Item {
        let tag = /^\[Atelier\s*>\s*([0-9A-Za-z.+-]+)\]\s*/
        if let match = text.firstMatch(of: tag) {
            return Item(text: String(text[match.range.upperBound...]), needsAtelierAfter: String(match.1))
        }
        return Item(text: text)
    }

    /// The builds newer than `lastSeen` (the build of the last launch that showed or skipped the notes) up to
    /// `current`, newest first, at most `max`. Without `lastSeen`: the newest build up to `current` alone.
    public static func due(_ releases: [Release], since lastSeen: Int?, current: Int, max: Int = maxShown) -> [Release] {
        let shown = releases.filter { $0.build <= current }.sorted { $0.build > $1.build }
        guard let lastSeen else { return Array(shown.prefix(1)) }
        return Array(shown.filter { $0.build > lastSeen }.prefix(max))
    }

    /// The recent builds up to `current`, newest first, for Settings › What's New.
    public static func recent(_ releases: [Release], current: Int, max: Int = maxShown) -> [Release] {
        Array(releases.filter { $0.build <= current }.sorted { $0.build > $1.build }.prefix(max))
    }

    /// What this launch shows after an update: nil when nothing is due. A first install shows nothing (there is
    /// nothing it was updated from); a phone already paired with a computer but with no build recorded is updating
    /// from a build before "What's new", and sees the newest build's notes.
    public static func toShow(_ releases: [Release], lastSeen: Int?, current: Int, paired: Bool) -> Presentation? {
        if lastSeen == nil, !paired { return nil }
        if let lastSeen, lastSeen >= current { return nil }
        let due = due(releases, since: lastSeen, current: current)
        return due.isEmpty ? nil : Presentation(releases: due, updatedFrom: lastSeen)
    }

    /// The sheet's contents: the builds, and the build the phone was updated from (nil: unknown, or opened from
    /// Settings).
    public struct Presentation: Equatable, Sendable {
        public var releases: [Release]
        public var updatedFrom: Int?

        public init(releases: [Release], updatedFrom: Int?) {
            self.releases = releases
            self.updatedFrom = updatedFrom
        }
    }
}

/// Atelier's versions (`0.2.0-beta.36`), compared as semantic versions: numbers by value, a pre-release before its
/// release, pre-release parts one by one (numbers before words).
public enum AtelierVersion {
    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let (coreA, preA) = split(a)
        let (coreB, preB) = split(b)
        for i in 0..<max(coreA.count, coreB.count) {
            let x = i < coreA.count ? coreA[i] : 0
            let y = i < coreB.count ? coreB[i] : 0
            if x != y { return x < y ? .orderedAscending : .orderedDescending }
        }
        switch (preA, preB) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedDescending
        case (_, nil): return .orderedAscending
        case let (pa?, pb?):
            for i in 0..<max(pa.count, pb.count) {
                guard i < pa.count else { return .orderedAscending }
                guard i < pb.count else { return .orderedDescending }
                let order = part(pa[i], pb[i])
                if order != .orderedSame { return order }
            }
            return .orderedSame
        }
    }

    /// The numbers before `-`, and the dot-separated parts after it; build metadata (`+…`) doesn't count.
    private static func split(_ version: String) -> ([Int], [Substring]?) {
        let plain = version.split(separator: "+", maxSplits: 1).first ?? ""
        let halves = plain.split(separator: "-", maxSplits: 1)
        let core = (halves.first ?? "").split(separator: ".").map { Int($0) ?? 0 }
        return (core, halves.count > 1 ? halves[1].split(separator: ".") : nil)
    }

    private static func part(_ a: Substring, _ b: Substring) -> ComparisonResult {
        switch (Int(a), Int(b)) {
        case let (x?, y?): x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        case (_?, nil): .orderedAscending
        case (nil, _?): .orderedDescending
        case (nil, nil): a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
        }
    }
}
