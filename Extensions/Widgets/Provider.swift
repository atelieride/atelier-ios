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
        Self.placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(Self.entry(preview: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        completion(Timeline(entries: Self.entries(), policy: .atEnd))
    }

    static var placeholder: SnapshotEntry { SnapshotEntry(date: .now, snapshot: WidgetFixtures.sample) }

    /// What a widget shows now. The system's widget gallery shows the sample world until there is something of the
    /// person's own.
    static func entry(preview: Bool) -> SnapshotEntry {
        let store = WidgetStore.shared
        let snapshot = store?.load()
        wear(snapshot)
        return SnapshotEntry(date: .now, snapshot: preview ? snapshot ?? WidgetFixtures.sample : snapshot,
                             requestIndex: store?.requestIndex ?? 0)
    }

    /// Widgets wear the app's colors: every widget is drawn from the snapshot just read, in this process.
    private static func wear(_ snapshot: WidgetSnapshot?) {
        LiveLook.shared.wear(palette: snapshot?.palette)
    }

    /// The stored snapshot, from now to the end of the span.
    static func entries() -> [SnapshotEntry] {
        let store = WidgetStore.shared
        let snapshot = store?.load()
        wear(snapshot)
        let requestIndex = store?.requestIndex ?? 0
        let now = Date()
        return stride(from: 0, through: span, by: step).map { offset in
            SnapshotEntry(date: now.addingTimeInterval(offset), snapshot: snapshot, requestIndex: requestIndex)
        }
    }
}

/// The timeline of a widget the person sets up (a session, shortcuts, an account): the same entries, drawn as its
/// configuration has them.
struct ConfiguredProvider<Configuration: SnapshotConfiguration>: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotProvider.placeholder
    }

    func snapshot(for configuration: Configuration, in context: Context) async -> SnapshotEntry {
        configuration.configured(SnapshotProvider.entry(preview: context.isPreview))
    }

    func timeline(for configuration: Configuration, in context: Context) async -> Timeline<SnapshotEntry> {
        Timeline(entries: SnapshotProvider.entries().map(configuration.configured), policy: .atEnd)
    }
}
