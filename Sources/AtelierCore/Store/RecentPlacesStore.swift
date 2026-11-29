import Foundation

/// The places this device started or opened sessions in, per computer, most recent first: what a new session
/// suggests before anything else. Kept on the device only, like the list's folds.
public struct RecentPlacesStore: @unchecked Sendable {
    /// How many places a computer keeps.
    static let limit = 8

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    private static func key(_ computer: UUID) -> String { "recentPlaces.\(computer.uuidString)" }

    public func places(for computer: UUID) -> [PlaceRef] {
        defaults.data(forKey: Self.key(computer)).flatMap { try? JSONDecoder().decode([PlaceRef].self, from: $0) } ?? []
    }

    /// Puts `ref` first, once, and drops the oldest places beyond the limit.
    public func record(_ ref: PlaceRef, for computer: UUID) {
        let kept = [ref] + places(for: computer).filter { $0 != ref }
        guard let data = try? JSONEncoder().encode(Array(kept.prefix(Self.limit))) else { return }
        defaults.set(data, forKey: Self.key(computer))
    }

    /// Drops every place of `computer`: it was unpaired, and the device keeps nothing of it.
    public func forget(_ computer: UUID) {
        defaults.removeObject(forKey: Self.key(computer))
    }
}
