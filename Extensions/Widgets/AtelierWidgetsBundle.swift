import SwiftUI
import WidgetKit

/// Atelier's widgets and controls, and voice mode's Live Activity. The widgets draw the snapshot the app keeps in the App Group, at their own margins
/// (the system's are off: each view pads itself, so rows and tiles can reach closer to the edge), and every tap is a
/// link into the app; the controls open the app through intents that hand it the same links.
@main
struct AtelierWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NeedsYouWidget()
        OverviewWidget()
        SessionsWidget()
        SessionWidget()
        NewSessionWidget()
        UsageWidget()
        NewSessionControl()
        NewTerminalControl()
        NeedsYouControl()
        VoiceLiveActivity()
    }
}

/// How many sessions wait and the first in line (small); the first request with Allow and Deny, or Answer for a
/// question (medium); on the Lock Screen the counts in a line, the count on a disc, or the first in line.
struct NeedsYouWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.needsYou, provider: SnapshotProvider()) { entry in
            NeedsYouFace(entry: entry)
        }
        .configurationDisplayName("Needs you")
        .description("The sessions waiting for you, and the first request to allow or deny.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

private struct NeedsYouFace: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemMedium: NeedsYouMedium(entry: entry, family: family)
        case .accessoryInline: NeedsYouInline(entry: entry)
        case .accessoryCircular: NeedsYouCircular(entry: entry)
        case .accessoryRectangular: NeedsYouRectangular(entry: entry)
        default: NeedsYouSmall(entry: entry, family: family)
        }
    }
}

/// The computer's sessions by state.
struct OverviewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.overview, provider: SnapshotProvider()) { entry in
            OverviewFace(entry: entry)
        }
        .configurationDisplayName("Overview")
        .description("Your Mac's sessions: waiting for you, working, ready for review.")
        .supportedFamilies([.systemSmall, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

private struct OverviewFace: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryRectangular: OverviewRectangular(entry: entry)
        default: OverviewSmall(entry: entry, family: family)
        }
    }
}

/// Every session of the computer by state (large), or the four most recent as tiles (medium).
struct SessionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.sessions, provider: SnapshotProvider()) { entry in
            SessionsFace(entry: entry)
        }
        .configurationDisplayName("Sessions")
        .description("Your Mac's sessions by state, or the latest four; a tap opens one.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct SessionsFace: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemLarge: SessionsLarge(entry: entry, family: family)
        default: SessionsMedium(entry: entry, family: family)
        }
    }
}

/// One session, the one the person picks (the latest working one until then, or once it has gone): what it is doing
/// now and how it ended.
struct SessionWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKind.session, intent: SessionWidgetConfig.self,
                               provider: ConfiguredProvider<SessionWidgetConfig>()) { entry in
            SessionSmall(entry: entry, family: .systemSmall)
        }
        .configurationDisplayName("Session")
        .description("One session: what it does now and how it ended.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

/// Shortcuts that start Claude or a terminal in a project, the ones the person picks (Claude in the first projects
/// until then); "Other…" asks in the app. On the Lock Screen, one button.
struct NewSessionWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKind.newSession, intent: LauncherConfig.self,
                               provider: ConfiguredProvider<LauncherConfig>()) { entry in
            NewSessionFace(entry: entry)
        }
        .configurationDisplayName("New session")
        .description("Start Claude or a terminal in a project with one tap.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
        .contentMarginsDisabled()
    }
}

private struct NewSessionFace: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemMedium: LauncherMedium(entry: entry, family: family)
        case .accessoryCircular: LauncherCircular(entry: entry)
        default: LauncherSmall(entry: entry, family: family)
        }
    }
}

/// The five-hour and seven-day limits of Claude: one account (small, and the Lock Screen's), or two (medium); the one
/// the person picks first, the default one until then.
struct UsageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKind.usage, intent: UsageConfig.self,
                               provider: ConfiguredProvider<UsageConfig>()) { entry in
            UsageFace(entry: entry)
        }
        .configurationDisplayName("Claude usage")
        .description("How much of your Claude limits is used, and when they reset.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

private struct UsageFace: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemMedium: UsageMedium(entry: entry, family: family)
        case .accessoryRectangular: UsageRectangular(entry: entry)
        default: UsageSmall(entry: entry, family: family)
        }
    }
}
