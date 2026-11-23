import AtelierCore
import WidgetKit

/// Every widget's timeline: the snapshot the app keeps in the App Group, drawn now and again every five minutes for
/// an hour (the times it shows move on, and it may turn stale), then read afresh. The app and the notification
/// extension also reload the timelines whenever they change the snapshot.
struct SnapshotProvider: TimelineProvider {
    /// How often an entry redraws the same snapshot, and for how long.
    static let step: TimeInterval = 5 * 60
    static let span: TimeInterval = 60 * 60

    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: WidgetFixtures.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let store = WidgetStore.shared
        let snapshot = store?.load()
        // The system's widget gallery shows the sample world until there is something of the person's own.
        completion(SnapshotEntry(date: .now, snapshot: context.isPreview ? snapshot ?? WidgetFixtures.sample : snapshot,
                                 requestIndex: store?.requestIndex ?? 0))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let store = WidgetStore.shared
        let snapshot = store?.load()
        let requestIndex = store?.requestIndex ?? 0
        let now = Date()
        let entries = stride(from: 0, through: Self.span, by: Self.step).map { offset in
            SnapshotEntry(date: now.addingTimeInterval(offset), snapshot: snapshot, requestIndex: requestIndex)
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}
