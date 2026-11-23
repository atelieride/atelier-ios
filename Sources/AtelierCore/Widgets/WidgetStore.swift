import Foundation

/// Where the widget snapshot lives: `snapshot.json` in a folder of the App Group container, written by the app,
/// patched by the notification extension, read by every widget; beside it `request-index`, the waiting request the
/// Needs you widget shows. Both are protected *until first user authentication*: Lock Screen widgets read them while
/// the phone is locked.
public struct WidgetStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The App Group's store; nil when this process has no App Group container (then there is nothing to feed).
    public static var shared: WidgetStore? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedGroup.identifier)
            .map { WidgetStore(directory: $0.appending(path: "Widgets", directoryHint: .isDirectory)) }
    }

    var snapshotURL: URL { directory.appending(path: "snapshot.json") }
    var requestIndexURL: URL { directory.appending(path: "request-index") }

    /// The stored snapshot; nil when there is none or it can't be read.
    public func load() -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    public func save(_ snapshot: WidgetSnapshot) throws {
        try write(JSONEncoder().encode(snapshot), to: snapshotURL)
    }

    /// Nothing to show any more: the snapshot and the request index go.
    public func clear() throws {
        for url in [snapshotURL, requestIndexURL] {
            do {
                try FileManager.default.removeItem(at: url)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                // Already gone.
            }
        }
    }

    /// Which waiting request the Needs you widget shows (its arrow moves it on); 0 until set. A write that fails
    /// leaves the last one.
    public var requestIndex: Int {
        get {
            guard let data = try? Data(contentsOf: requestIndexURL) else { return 0 }
            return Int(String(decoding: data, as: UTF8.self)) ?? 0
        }
        nonmutating set {
            try? write(Data(String(newValue).utf8), to: requestIndexURL)
        }
    }

    /// The stored snapshot after a notice from `computer`, saved only when that changed what widgets show; true when it
    /// did. Nothing stored: nothing to patch. Widgets follow one computer: another paired computer's notice is about
    /// sessions they don't list, and changes nothing.
    public func patch(with notice: PushNotice, from computer: UUID, now: Date) throws -> Bool {
        guard let snapshot = load(), snapshot.computer.id == computer else { return false }
        let patched = snapshot.applying(notice, now: now)
        guard !patched.showsTheSame(as: snapshot) else { return false }
        try save(patched)
        return true
    }

    /// Atomic, so a widget never reads half a file; readable while locked once the phone was unlocked after a
    /// restart.
    static let writing: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try data.write(to: url, options: Self.writing)
    }
}

extension WidgetSnapshot {
    /// Whether two snapshots show the same, whenever each was made.
    func showsTheSame(as other: WidgetSnapshot) -> Bool {
        var other = other
        other.updatedAt = updatedAt
        return self == other
    }
}
