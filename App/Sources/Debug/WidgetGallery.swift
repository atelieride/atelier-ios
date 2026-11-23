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

    /// Every widget the gallery draws, with its cases in the order they show: the everyday ones first, then the cases
    /// a widget must survive.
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

    /// The Home Screen widgets shown: the section's alone, none for the Lock Screen's section, all otherwise.
    private var shown: [GalleryWidget] {
        if section == LockScreenGallery.section { return [] }
        let one = widgets.filter { $0.id == section }
        return one.isEmpty ? widgets : one
    }

    /// The Lock Screen's widgets: alone in their section, or after all the others.
    private var showsLockScreen: Bool { section == LockScreenGallery.section || shown.count == widgets.count }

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
                if showsLockScreen {
                    LockScreenGallery(now: now)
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
            // "question" is the sample with its arrow moved on once: its second waiting request, a question.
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

// MARK: Lock Screen

/// The Lock Screen's widgets as iOS draws them there, in one color (vibrant), on a dark wallpaper: for each case the
/// line above the clock, then the two rows under it as a Lock Screen holds them (the first in line, the count and New
/// session; the overview and usage). "locked" is the sample while the phone is locked: titles hidden, counts kept.
private struct LockScreenGallery: View {
    static let section = "lock-screen"
    static let cases = ["sample", "locked", "allClear", "crowded", "stale", "noLimits", "empty"]

    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Lock Screen").sectionLabelStyle()
            ForEach(Self.cases, id: \.self) { name in
                VStack(spacing: 6) {
                    LockScreenScene(name: name, entry: SnapshotEntry(
                        date: now, snapshot: WidgetFixtures.named(name == "locked" ? "sample" : name, at: now)))
                    Text(name)
                        .font(AuroraFont.ui(11, .medium, relativeTo: .caption2))
                        .foregroundStyle(Aurora.text2)
                }
            }
        }
    }
}

/// One Lock Screen: every accessory widget drawn from one entry, at its family's size on an iPhone 17 Pro.
private struct LockScreenScene: View {
    let name: String
    let entry: SnapshotEntry

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 2) {
                cell("needs-you", .accessoryInline) { NeedsYouInline(entry: entry) }
                if name == "sample" {
                    // The clock the widgets sit around, faded so that the widgets are what the eye lands on.
                    Text("9:41")
                        .font(AuroraFont.ui(80, .semibold, relativeTo: .largeTitle))
                        .tracking(-1.6)
                        .foregroundStyle(Aurora.lockClock)
                        .frame(height: 84)
                        .accessibilityHidden(true)
                }
            }
            HStack(spacing: 12) {
                cell("needs-you", .accessoryRectangular) { NeedsYouRectangular(entry: entry) }
                cell("needs-you", .accessoryCircular) { NeedsYouCircular(entry: entry) }
                cell("new-session", .accessoryCircular) { LauncherCircular(entry: entry) }
            }
            HStack(spacing: 12) {
                cell("overview", .accessoryRectangular) { OverviewRectangular(entry: entry) }
                cell("usage", .accessoryRectangular) { UsageRectangular(entry: entry) }
            }
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .background {
            LockWallpaper().clipShape(RoundedRectangle(cornerRadius: Aurora.widgetRadius, style: .continuous))
        }
        .environment(\.widgetRenderingMode, .vibrant)
        .redacted(reason: name == "locked" ? .privacy : [])
    }

    /// A widget at its size, found by the tests as `gallery-<widget>-<family>-<case>`.
    private func cell(_ widget: String, _ family: WidgetFamily, @ViewBuilder _ face: () -> some View) -> some View {
        let size = GalleryCase.size(family)
        return face()
            .frame(width: size.width, height: size.height)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("gallery-\(widget)-\(GalleryCase.familyName(family))-\(name)")
    }
}

/// A Lock Screen wallpaper in Aurora's colors: indigo night, violet from the top, pink from the bottom corner.
private struct LockWallpaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Aurora.lockWallpaperTop, Aurora.lockWallpaperBottom], startPoint: .top,
                           endPoint: .bottom)
            GeometryReader { geometry in
                let size = geometry.size
                EllipticalGradient(colors: [Aurora.violet.opacity(0.42), Aurora.violet.opacity(0)], center: .center,
                                   startRadiusFraction: 0, endRadiusFraction: 0.5)
                    .frame(width: size.width * 1.4, height: size.height * 1.1)
                    .position(x: size.width / 2, y: 0)
                EllipticalGradient(colors: [Aurora.pink.opacity(0.26), Aurora.pink.opacity(0)], center: .center,
                                   startRadiusFraction: 0, endRadiusFraction: 0.5)
                    .frame(width: size.width * 1.2, height: size.height)
                    .position(x: size.width * 0.85, y: size.height)
            }
        }
        .accessibilityHidden(true)
    }
}
#endif
