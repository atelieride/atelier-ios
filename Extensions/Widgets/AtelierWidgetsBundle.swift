import SwiftUI
import WidgetKit

/// Atelier's widgets. They draw the snapshot the app keeps in the App Group, at their own margins (the canvas's), and
/// every tap is a link into the app.
@main
struct AtelierWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NeedsYouWidget()
        OverviewWidget()
    }
}

/// How many sessions wait and the first in line (small); the first request with Allow and Deny, or Answer for a
/// question (medium).
struct NeedsYouWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.needsYou, provider: SnapshotProvider()) { entry in
            NeedsYouFace(entry: entry)
        }
        .configurationDisplayName("Needs you")
        .description("The sessions waiting for you, and the first request to allow or deny.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

private struct NeedsYouFace: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemMedium: NeedsYouMedium(entry: entry, family: family)
        default: NeedsYouSmall(entry: entry, family: family)
        }
    }
}

/// The computer's sessions by state.
struct OverviewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.overview, provider: SnapshotProvider()) { entry in
            OverviewSmall(entry: entry, family: .systemSmall)
        }
        .configurationDisplayName("Overview")
        .description("Your Mac's sessions: waiting for you, working, ready for review.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}
