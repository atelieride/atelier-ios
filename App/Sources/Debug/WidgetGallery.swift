#if DEBUG
import AtelierCore
import SwiftUI
import WidgetKit

/// Debug only (`-WidgetGallery YES`): every widget view at its family's real size on an iPhone 17 Pro, for each
/// fixture, with the widget's own background and corner radius on a dark wallpaper, as the Home Screen shows them.
/// The UI tests read it and screenshot it. `section` (`-WidgetGallerySection needs-you`) shows one widget alone.
struct WidgetGallery: View {
    let section: String?
    /// One clock for every fixture and entry, so the times they show agree.
    private let now = Date()

    /// Every widget the gallery draws, with its cases in the order they show: the approved canvas's first.
    private var widgets: [GalleryWidget] {
        [
            GalleryWidget(id: "needs-you", title: "Needs you", variants: [
                (.systemSmall, "sample", 0), (.systemSmall, "allClear", 0),
                (.systemMedium, "sample", 0), (.systemMedium, "question", 1),
                (.systemSmall, "patchedWaiting", 0), (.systemSmall, "crowded", 0),
                (.systemMedium, "patchedWaiting", 0), (.systemMedium, "allClear", 0),
                (.systemSmall, "stale", 0), (.systemSmall, "empty", 0),
                (.systemMedium, "crowded", 0), (.systemMedium, "stale", 0), (.systemMedium, "empty", 0),
            ]) { entry, family in
                family == .systemMedium
                    ? AnyView(NeedsYouMedium(entry: entry, family: family))
                    : AnyView(NeedsYouSmall(entry: entry, family: family))
            },
            GalleryWidget(id: "overview", title: "Overview",
                          variants: WidgetFixtures.names.map { (.systemSmall, $0, 0) }) { entry, family in
                AnyView(OverviewSmall(entry: entry, family: family))
            },
            GalleryWidget(id: "sessions", title: "Sessions", variants: [
                (.systemLarge, "sample", 0), (.systemMedium, "sample", 0),
                (.systemLarge, "crowded", 0), (.systemMedium, "crowded", 0),
                (.systemMedium, "noSessions", 0), (.systemLarge, "noSessions", 0),
                (.systemLarge, "stale", 0), (.systemMedium, "stale", 0),
                (.systemLarge, "empty", 0), (.systemMedium, "empty", 0),
            ]) { entry, family in
                family == .systemLarge
                    ? AnyView(SessionsLarge(entry: entry, family: family))
                    : AnyView(SessionsMedium(entry: entry, family: family))
            },
            GalleryWidget(id: "session", title: "Session", variants: [
                (.systemSmall, "sample", 0), (.systemSmall, "ready", 0),
                (.systemSmall, "crowded", 0), (.systemSmall, "noSessions", 0),
                (.systemSmall, "stale", 0), (.systemSmall, "empty", 0),
            ]) { entry, family in
                AnyView(SessionSmall(entry: entry, family: family))
            },
            GalleryWidget(id: "new-session", title: "New session", variants: [
                (.systemSmall, "sample", 0), (.systemSmall, "oneButton", 0),
                (.systemMedium, "sample", 0), (.systemSmall, "longNames", 0), (.systemSmall, "empty", 0),
                (.systemMedium, "longNames", 0), (.systemMedium, "noSessions", 0), (.systemMedium, "empty", 0),
            ]) { entry, family in
                family == .systemMedium
                    ? AnyView(LauncherMedium(entry: entry, family: family))
                    : AnyView(LauncherSmall(entry: entry, family: family))
            },
            GalleryWidget(id: "usage", title: "Claude usage", variants: [
                (.systemSmall, "sample", 0), (.systemSmall, "nearLimit", 0),
                (.systemMedium, "sample", 0), (.systemMedium, "oneAccount", 0),
                (.systemSmall, "oneWindow", 0), (.systemSmall, "noLimits", 0),
                (.systemMedium, "oneWindow", 0), (.systemMedium, "noLimits", 0),
                (.systemSmall, "stale", 0), (.systemSmall, "empty", 0),
                (.systemMedium, "stale", 0), (.systemMedium, "empty", 0),
            ]) { entry, family in
                family == .systemMedium
                    ? AnyView(UsageMedium(entry: entry, family: family))
                    : AnyView(UsageSmall(entry: entry, family: family))
            },
        ]
    }

    private var shown: [GalleryWidget] {
        let one = widgets.filter { $0.id == section }
        return one.isEmpty ? widgets : one
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                ForEach(shown) { widget in
                    VStack(alignment: .leading, spacing: 18) {
                        Text(widget.title).sectionLabelStyle()
                        ForEach(Array(rows(widget).enumerated()), id: \.offset) { _, row in
                            HStack(alignment: .top, spacing: 24) {
                                ForEach(row) { item in
                                    GalleryCell(item: item, face: widget.face(item.entry, item.family))
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 19)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .background(AuroraBackground())
        .environment(\.widgetGallery, true)
    }

    /// The cases in rows as the Home Screen lays them out: two small widgets side by side, a medium or large alone.
    private func rows(_ widget: GalleryWidget) -> [[GalleryCase]] {
        var rows: [[GalleryCase]] = []
        for item in widget.cases(at: now) {
            if let last = rows.last, last.count < GalleryCase.perRow(item.family),
               last.allSatisfy({ $0.family == item.family }) {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows
    }
}

/// One widget in the gallery: its cases (family, fixture or a named variant, request index) and how to draw it.
private struct GalleryWidget: Identifiable {
    let id: String
    let title: String
    let variants: [(family: WidgetFamily, fixture: String, requestIndex: Int)]
    let face: (SnapshotEntry, WidgetFamily) -> AnyView

    func cases(at now: Date) -> [GalleryCase] {
        variants.map { family, name, requestIndex in
            // "question" is the sample with its arrow moved on once: the canvas's second request.
            // "ready" is the sample with the finished session pinned.
            // "oneButton" is the sample with one shortcut, which makes the small launcher one big button.
            let fixture = ["question", "ready", "oneButton"].contains(name) ? "sample" : name
            var shortcuts: [LaunchShortcut]?
            if id == "new-session" {
                if name == "oneButton" {
                    shortcuts = Array(WidgetFixtures.mediumShortcuts.prefix(1))
                } else if family == .systemMedium {
                    shortcuts = WidgetFixtures.mediumShortcuts
                }
            }
            return GalleryCase(widget: id, family: family, name: name, entry: SnapshotEntry(
                date: now, snapshot: WidgetFixtures.named(fixture, at: now), requestIndex: requestIndex,
                pinned: name == "ready" ? "s-reconnect" : nil, shortcuts: shortcuts))
        }
    }
}

private struct GalleryCase: Identifiable {
    let widget: String
    let family: WidgetFamily
    let name: String
    let entry: SnapshotEntry

    /// `gallery-<widget>-<family>-<fixture>`, what the UI tests look for.
    var id: String { "gallery-\(widget)-\(Self.familyName(family))-\(name)" }

    static func familyName(_ family: WidgetFamily) -> String {
        switch family {
        case .systemSmall: "small"
        case .systemMedium: "medium"
        case .systemLarge: "large"
        case .accessoryRectangular: "rectangular"
        case .accessoryCircular: "circular"
        case .accessoryInline: "inline"
        default: "other"
        }
    }

    /// A widget's size on an iPhone 17 Pro's Home Screen and Lock Screen.
    static func size(_ family: WidgetFamily) -> CGSize {
        switch family {
        case .systemMedium: CGSize(width: 364, height: 170)
        case .systemLarge: CGSize(width: 364, height: 382)
        case .accessoryRectangular: CGSize(width: 172, height: 76)
        case .accessoryCircular: CGSize(width: 76, height: 76)
        case .accessoryInline: CGSize(width: 300, height: 22)
        default: CGSize(width: 170, height: 170)
        }
    }

    static func perRow(_ family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall, .accessoryRectangular: 2
        case .accessoryCircular: 4
        default: 1
        }
    }
}

/// A widget at its real size, lifted off the wallpaper, its fixture's name under it as the Home Screen puts the app's.
private struct GalleryCell: View {
    let item: GalleryCase
    let face: AnyView

    var body: some View {
        let size = GalleryCase.size(item.family)
        VStack(spacing: 6) {
            face
                .frame(width: size.width, height: size.height)
                .background {
                    RoundedRectangle(cornerRadius: Aurora.widgetRadius, style: .continuous)
                        .fill(Aurora.bg0)
                        .shadow(color: Aurora.widgetShadow, radius: 12, y: 10)
                }
                // One element holding the widget's own, so a test finds what this case shows.
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(item.id)
            Text(item.name)
                .font(AuroraFont.ui(11, .medium, relativeTo: .caption2))
                .foregroundStyle(Aurora.text2)
        }
    }
}
#endif
