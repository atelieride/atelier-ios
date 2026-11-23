import AtelierCore
import SwiftUI
import WidgetKit

// What every widget is drawn with, in the app's look: the entry, the kinds, short times, the mark, a session's avatar
// with its state ring, section labels, the "Updated 25m ago" line, the "Pair your Mac" state and the widget's own
// background. Compiled into the widget extension and into the app, whose Debug gallery draws every widget.

// MARK: Entry and kinds

/// What a widget draws at `date`: the snapshot the app keeps (nil: nothing paired, or the last computer unpaired),
/// and which waiting request the Needs you widget shows (`WidgetSnapshot.request(at:)`).
struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    var requestIndex = 0
    /// The session a Session widget shows (its id); nil: `defaultPinned`.
    var pinned: String?
    /// The tiles a New session widget shows; nil: Claude in the first projects (`defaultShortcuts`).
    var shortcuts: [LaunchShortcut]?
    /// The account a Claude usage widget shows first (its id); nil: the default one.
    var account: String?
}

enum WidgetKind {
    static let needsYou = "dev.useatelier.ios.widget.needs-you"
    static let overview = "dev.useatelier.ios.widget.overview"
    static let sessions = "dev.useatelier.ios.widget.sessions"
    static let session = "dev.useatelier.ios.widget.session"
    static let newSession = "dev.useatelier.ios.widget.new-session"
    static let usage = "dev.useatelier.ios.widget.usage"
}

// MARK: Time

enum WidgetTime {
    /// How long before `date` the moment `ms` (milliseconds since 1970) was: "now", "2m", "3h", "4d".
    static func short(_ ms: Double, at date: Date) -> String {
        // A computer's clock a little ahead of the phone's reads as now, never as a negative time.
        let seconds = max(date.timeIntervalSince1970 - ms / 1000, 0)
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3600))h"
        default: return "\(Int(seconds / 86_400))d"
        }
    }

    /// What is left until `ms` (milliseconds since 1970): "3d 4h", "2h 14m", "47m"; whole units stand alone ("5d",
    /// "2h"); "now" once it has passed or is under a minute away.
    static func remaining(until ms: Double, at date: Date) -> String {
        let minutes = Int(((ms / 1000 - date.timeIntervalSince1970) / 60).rounded())
        guard minutes >= 1 else { return "now" }
        let (days, hours, rest) = (minutes / 1440, minutes % 1440 / 60, minutes % 60)
        func pair(_ big: Int, _ bigUnit: String, _ small: Int, _ smallUnit: String) -> String {
            small == 0 ? "\(big)\(bigUnit)" : "\(big)\(bigUnit) \(small)\(smallUnit)"
        }
        if days > 0 { return pair(days, "d", hours, "h") }
        if hours > 0 { return pair(hours, "h", rest, "m") }
        return "\(rest)m"
    }

    /// "Updated 25m ago": how old the snapshot is.
    static func updated(_ updatedAt: Date, at date: Date) -> String {
        "Updated \(short(updatedAt.timeIntervalSince1970 * 1000, at: date)) ago"
    }
}

// MARK: Mark, avatar, labels

/// The Atelier mark as widgets wear it: a Λ without crossbar on a tile of the brand gradient.
struct WidgetMark: View {
    var size: CGFloat = 18

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Aurora.brand)
            .overlay {
                Lambda()
                    .stroke(Aurora.onBrand, style: StrokeStyle(lineWidth: size * 0.084, lineCap: .round, lineJoin: .round))
                    .frame(width: size * 0.56, height: size * 0.56)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// Λ in a 12-unit square, as the brand mark draws it.
    private struct Lambda: Shape {
        func path(in rect: CGRect) -> Path {
            let unit = rect.width / 12
            var path = Path()
            path.move(to: CGPoint(x: rect.minX + 2.5 * unit, y: rect.minY + 10 * unit))
            path.addLine(to: CGPoint(x: rect.minX + 6 * unit, y: rect.minY + 2 * unit))
            path.addLine(to: CGPoint(x: rect.minX + 9.5 * unit, y: rect.minY + 10 * unit))
            return path
        }
    }
}

/// A session's initial on a tile of its color, ringed in its state's color (1.5 pt, 2 pt off the tile) as the app's
/// rows are: amber while it waits, rose on an error, sky while it works, green when it is ready for review.
struct WidgetAvatar: View {
    let item: WidgetSnapshot.Item
    var size: CGFloat = 30

    private var initial: String {
        item.title.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "?"
    }

    static func ring(_ item: WidgetSnapshot.Item) -> Color? {
        switch item.state {
        case .waiting: Aurora.waiting
        case .error: Aurora.error
        case .running: Aurora.working
        case .done: item.section == .review ? Aurora.done : nil
        case .idle, .unknown: nil
        }
    }

    var body: some View {
        let radius = size * 0.3
        let tile = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let color = Aurora.sessionColor(item.color)
        tile.fill(Aurora.bg3)
            .overlay { tile.fill(color.opacity(0.16)) }
            .overlay {
                Text(initial)
                    .font(AuroraFont.ui(size * 0.48, .semibold, relativeTo: .body))
                    .foregroundStyle(color)
                    .minimumScaleFactor(0.5)
            }
            .overlay {
                if let ring = Self.ring(item) {
                    // The ring's inner edge sits 2 pt off the tile, its outer edge 3.5 pt.
                    RoundedRectangle(cornerRadius: radius + 3.5, style: .continuous)
                        .strokeBorder(ring, lineWidth: 1.5)
                        .padding(-3.5)
                }
            }
            .frame(width: size, height: size)
            // The title beside it says who it is; its initial would only repeat it.
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(true)
    }
}

/// A widget's section label: 10.5 pt, uppercase, spaced out.
struct WidgetLabel: View {
    let text: String
    var color: Color = Aurora.text3

    init(_ text: String, color: Color = Aurora.text3) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(AuroraFont.ui(10.5, .semibold, relativeTo: .caption2))
            .tracking(0.84)
            .textCase(.uppercase)
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

/// "Updated 25m ago" with a clock: shown once a snapshot is more than ten minutes old.
struct UpdatedNote: View {
    let snapshot: WidgetSnapshot
    let date: Date

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "clock")
                .font(.system(size: 9, weight: .semibold))
                .accessibilityHidden(true)
            Text(WidgetTime.updated(snapshot.updatedAt, at: date))
                .font(AuroraFont.mono(10.5, relativeTo: .caption2))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(Aurora.text3)
        .accessibilityElement(children: .combine)
    }
}

/// A state's disc: a soft fill and rim in its color around a glyph (All clear's check, Pair your Mac's devices).
struct StateDisc: View {
    let systemImage: String
    let tint: Color
    var size: CGFloat = 36

    var body: some View {
        Circle()
            .fill(tint.opacity(0.14))
            .overlay { Circle().strokeBorder(tint.opacity(0.35), lineWidth: 1) }
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.44, weight: .bold))
                    .foregroundStyle(tint)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: Pair your Mac

/// Before any pairing, or once the last computer is unpaired: every widget says what to do, and a tap opens the app
/// (no link: the app opens on its pairing screen).
struct PairYourMac: View {
    /// The widget's name, in its header.
    let widget: String
    let family: WidgetFamily

    private static let title = "Pair your Mac"
    private static let message = "Open the app and scan the code on your Mac"

    var body: some View {
        Group {
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Spacer(minLength: 8)
                    StateDisc(systemImage: "laptopcomputer.and.iphone", tint: Aurora.violetLight)
                    Text(Self.title)
                        .font(AuroraFont.ui(17, .semibold, relativeTo: .headline))
                        .foregroundStyle(Aurora.text)
                        .padding(.top, 10)
                    Text(Self.message)
                        .font(AuroraFont.ui(11.5, relativeTo: .caption))
                        .foregroundStyle(Aurora.text3)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .padding(.top, 2)
                }
                .padding(15)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Spacer(minLength: 8)
                    HStack(spacing: 14) {
                        StateDisc(systemImage: "laptopcomputer.and.iphone", tint: Aurora.violetLight, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.title)
                                .font(AuroraFont.ui(17, .semibold, relativeTo: .headline))
                                .foregroundStyle(Aurora.text)
                            Text(Self.message)
                                .font(AuroraFont.ui(12, relativeTo: .caption))
                                .foregroundStyle(Aurora.text3)
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .padding(.vertical, 15)
                .padding(.horizontal, 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetChrome(.pairing, family: family)
    }

    private var header: some View {
        HStack {
            WidgetLabel(widget)
            Spacer(minLength: 6)
            WidgetMark()
        }
    }
}

// MARK: Background

/// What a widget's background says: amber while sessions wait, green when all is clear, violet before a pairing.
enum WidgetTone {
    case plain, waiting, clear, pairing
    /// The one big New session button: a violet rim.
    case launch
    /// A pinned session's state: its color glows from the top-trailing corner and tints the rim.
    case session(Color)

    /// The glow in the widget's top corner (leading, or trailing for a session) and its strength.
    var glow: (color: Color, opacity: Double, trailing: Bool)? {
        switch self {
        case .plain, .launch: nil
        case .waiting: (Aurora.waiting, 0.22, false)
        case .clear: (Aurora.done, 0.16, false)
        case .pairing: (Aurora.violet, 0.24, false)
        case .session(let color): (color, 0.19, true)
        }
    }

    var rim: Color {
        switch self {
        case .waiting: Aurora.waiting.opacity(0.28)
        case .launch: Aurora.violetSoft.opacity(0.24)
        case .session(let color): color.opacity(0.22)
        default: Aurora.widgetRim
        }
    }
}

/// The widget's own background, whatever the wallpaper: indigo night at 165°, the tone's glow from the top-leading
/// corner (an ellipse wider than the widget on a small one, as tall as it on a medium), a hairline rim.
struct WidgetBackground: View {
    let tone: WidgetTone
    let family: WidgetFamily

    /// The glow ellipse's radii as fractions of the widget's width and height, and where along them it fades out.
    private var spread: (x: CGFloat, y: CGFloat, fade: CGFloat) {
        family == .systemSmall ? (1.3, 1.0, 0.55) : (0.9, 1.1, 0.6)
    }

    var body: some View {
        ZStack {
            Aurora.widgetBackground
            if let glow = tone.glow {
                GeometryReader { geometry in
                    let width = geometry.size.width * spread.x * spread.fade * 2
                    let height = geometry.size.height * spread.y * spread.fade * 2
                    // A medium's glow covers more of it: a little softer, it looks as strong as a small's.
                    let opacity = family == .systemSmall ? glow.opacity : glow.opacity * 0.82
                    EllipticalGradient(colors: [glow.color.opacity(opacity), glow.color.opacity(0)],
                                       center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                        .frame(width: width, height: height)
                        .position(x: glow.trailing ? geometry.size.width : 0, y: 0)
                }
                .clipped()
            }
        }
        .overlay { ContainerRelativeShape().strokeBorder(tone.rim, lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// Drawn in the app's Debug gallery, where there is no widget container to take the background.
    @Entry var widgetGallery = false
}

private struct WidgetChrome: ViewModifier {
    let tone: WidgetTone
    let family: WidgetFamily
    @Environment(\.widgetGallery) private var gallery

    func body(content: Content) -> some View {
        // Text grows with Dynamic Type up to what a widget's fixed size still holds whole.
        let content = content.dynamicTypeSize(...DynamicTypeSize.xLarge)
        if gallery {
            let shape = RoundedRectangle(cornerRadius: Aurora.widgetRadius, style: .continuous)
            content
                .background { WidgetBackground(tone: tone, family: family) }
                .containerShape(shape)
                .clipShape(shape)
        } else {
            content.containerBackground(for: .widget) { WidgetBackground(tone: tone, family: family) }
        }
    }
}

extension View {
    /// The widget's background for `tone`: the widget container's on the Home Screen, drawn and clipped here in the
    /// gallery.
    func widgetChrome(_ tone: WidgetTone, family: WidgetFamily) -> some View {
        modifier(WidgetChrome(tone: tone, family: family))
    }
}
