import AtelierCore
import SwiftUI
import WidgetKit

// New session: shortcuts to start Claude or a terminal in a project. Each tile is a link into the app, which starts
// the session on the computer and opens it. "Other…" opens the app's own New session sheet.

/// One tile, resolved against the snapshot.
struct LaunchTile: Identifiable {
    let name: String
    let subtitle: String
    let tint: Color
    let symbol: String
    let url: URL

    var id: String { url.absoluteString }
    var label: String { "\(name), \(subtitle)" }

    /// The tiles `shortcuts` make: a shortcut whose project the computer no longer lists is left out, and one given
    /// twice shows once (each tile is its own link). A Claude shortcut on another account than the default says which.
    static func tiles(_ shortcuts: [LaunchShortcut], in snapshot: WidgetSnapshot) -> [LaunchTile] {
        shortcuts.uniqued().compactMap { shortcut in
            guard let project = snapshot.project(shortcut.project) else { return nil }
            var subtitle = "Terminal"
            if shortcut.kind == .claude {
                subtitle = "Claude"
                if let account = snapshot.accounts.first(where: { $0.id == shortcut.account }), !account.isDefault {
                    subtitle += " · \(account.name)"
                }
            }
            return LaunchTile(
                name: project.name, subtitle: subtitle,
                tint: project.color.map { Aurora.projectColor($0) } ?? Aurora.violetSoft,
                symbol: shortcut.kind == .claude ? "folder" : "terminal",
                url: AtelierLink.new(computer: snapshot.computer.id, project: shortcut.project, kind: shortcut.kind,
                                     account: shortcut.account).url)
        }
    }
}

extension Array where Element == LaunchShortcut {
    /// Each shortcut once, where it first comes.
    func uniqued() -> [LaunchShortcut] {
        var seen = Set<LaunchShortcut>()
        return filter { seen.insert($0).inserted }
    }
}

/// The link of "Other…" and of a button with no project to name: the app asks.
func askLink(_ snapshot: WidgetSnapshot) -> URL {
    AtelierLink.new(computer: snapshot.computer.id, project: "", kind: .claude, account: nil).url
}

/// The plus on the brand gradient.
private struct PlusDisc: View {
    let size: CGFloat
    let glyph: CGFloat
    var weight: Font.Weight = .heavy

    var body: some View {
        Circle()
            .fill(Aurora.brand)
            .overlay {
                Image(systemName: "plus")
                    .font(.system(size: glyph, weight: weight))
                    .foregroundStyle(Aurora.onBrand)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: Small

struct LauncherSmall: View {
    let entry: SnapshotEntry
    let family: WidgetFamily

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot).widgetChrome(tone(snapshot), family: family)
        } else {
            PairYourMac(widget: "New session", family: family)
        }
    }

    private func shortcuts(_ snapshot: WidgetSnapshot) -> [LaunchTile] {
        LaunchTile.tiles(entry.shortcuts ?? snapshot.defaultShortcuts(4), in: snapshot)
    }

    private func tone(_ snapshot: WidgetSnapshot) -> WidgetTone {
        let count = entry.shortcuts?.count ?? 0
        return count == 1 || shortcuts(snapshot).isEmpty ? .launch : .plain
    }

    @ViewBuilder
    private func content(_ snapshot: WidgetSnapshot) -> some View {
        let tiles = shortcuts(snapshot)
        if tone(snapshot).isLaunch {
            // One big button: that shortcut, or the app's own sheet when there is none to show.
            bigButton(tiles.first, snapshot)
        } else {
            grid(Array(tiles.prefix(4)))
        }
    }

    private func grid(_ tiles: [LaunchTile]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("New session")
                    .font(AuroraFont.ui(13, .semibold, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                Spacer(minLength: 6)
                PlusDisc(size: 20, glyph: 10)
            }
            .frame(height: 20)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<2, id: \.self) { column in
                            if let tile = tiles[safe: row * 2 + column] {
                                SmallTile(tile: tile)
                            } else {
                                Color.clear
                            }
                        }
                    }
                }
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func bigButton(_ tile: LaunchTile?, _ snapshot: WidgetSnapshot) -> some View {
        Link(destination: tile?.url ?? askLink(snapshot)) {
            VStack(spacing: 4) {
                PlusDisc(size: 62, glyph: 26, weight: .bold)
                    .overlay { Circle().strokeBorder(Aurora.violetSoft.opacity(0.45), lineWidth: 1) }
                    .shadow(color: Aurora.pink.opacity(0.6), radius: 12, y: 8)
                Text("New session")
                    .font(AuroraFont.ui(14, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text)
                    .padding(.top, 10)
                Text(tile.map { "\($0.name) · \($0.subtitle)" } ?? "Choose a project")
                    .font(AuroraFont.ui(11, relativeTo: .caption))
                    .foregroundStyle(Aurora.text3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(15)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                // The brand glow behind the plus: the one big button reads as the widget's whole action.
                EllipticalGradient(colors: [Aurora.violet.opacity(0.30), Aurora.pink.opacity(0.10), Aurora.pink.opacity(0)],
                                   center: UnitPoint(x: 0.5, y: 0.35), startRadiusFraction: 0, endRadiusFraction: 0.6)
            }
        }
        .accessibilityLabel(tile.map { "New session, \($0.label)" } ?? "New session")
    }
}

private extension WidgetTone {
    var isLaunch: Bool {
        if case .launch = self { true } else { false }
    }
}

private struct SmallTile: View {
    let tile: LaunchTile

    var body: some View {
        Link(destination: tile.url) {
            VStack(alignment: .leading) {
                GlyphBox(tile: tile, size: 20, radius: 6, glyph: 11)
                Spacer(minLength: 0)
                Text(tile.name)
                    .font(AuroraFont.ui(11, .medium, relativeTo: .caption))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .tileSurface(Aurora.widgetTile)
        }
        .accessibilityLabel(tile.label)
    }
}

/// A project's glyph on a tint of its color.
private struct GlyphBox: View {
    let tile: LaunchTile
    let size: CGFloat
    let radius: CGFloat
    let glyph: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(tile.tint.opacity(0.17))
            .overlay {
                Image(systemName: tile.symbol)
                    .font(.system(size: glyph, weight: .semibold))
                    .foregroundStyle(tile.tint)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private extension View {
    /// A tile: a fill and a hairline rim in a rounded rectangle.
    func tileSurface(_ fill: Color, rim: Color = Aurora.widgetRim) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return background(shape.fill(fill)).overlay { shape.strokeBorder(rim, lineWidth: 1) }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: Medium

struct LauncherMedium: View {
    let entry: SnapshotEntry
    let family: WidgetFamily

    /// Five shortcuts and "Other…" fill the three columns of two rows.
    static let limit = 5

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot).widgetChrome(.plain, family: family)
        } else {
            PairYourMac(widget: "New session", family: family)
        }
    }

    private func content(_ snapshot: WidgetSnapshot) -> some View {
        let tiles = LaunchTile.tiles(entry.shortcuts ?? snapshot.defaultShortcuts(Self.limit), in: snapshot)
            .prefix(Self.limit)
        return VStack(alignment: .leading, spacing: 9) {
            header(snapshot.computer)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<3, id: \.self) { column in
                            let index = row * 3 + column
                            if index < tiles.count {
                                MediumTile(tile: tiles[tiles.startIndex + index])
                            } else if index == tiles.count {
                                OtherTile(url: askLink(snapshot))
                            } else {
                                Color.clear
                            }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(_ computer: WidgetSnapshot.Computer) -> some View {
        HStack(spacing: 8) {
            PlusDisc(size: 20, glyph: 10)
            Text("Start a session")
                .font(AuroraFont.ui(13, .semibold, relativeTo: .footnote))
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
            Spacer(minLength: 6)
            HStack(spacing: 5) {
                Circle().fill(computer.online ? Aurora.done : Aurora.text4).frame(width: 6, height: 6)
                Text(computer.name)
                    .font(AuroraFont.ui(11, relativeTo: .caption))
                    .foregroundStyle(Aurora.text2)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(Aurora.widgetControl.opacity(0.75)))
            .overlay { Capsule().strokeBorder(Aurora.widgetRim, lineWidth: 1) }
            .accessibilityElement(children: .combine)
        }
        .frame(height: 24)
    }
}

private struct MediumTile: View {
    let tile: LaunchTile

    var body: some View {
        Link(destination: tile.url) {
            HStack(spacing: 8) {
                GlyphBox(tile: tile, size: 26, radius: 8, glyph: 13)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tile.name)
                        .font(AuroraFont.ui(12, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text)
                        .lineLimit(1)
                    Text(tile.subtitle)
                        .font(AuroraFont.ui(10.5, relativeTo: .caption2))
                        .foregroundStyle(Aurora.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tileSurface(Aurora.widgetTile)
        }
        .accessibilityLabel(tile.label)
    }
}

/// The tile that asks: the app's own New session sheet, to pick any project, place or account.
private struct OtherTile: View {
    let url: URL

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Aurora.widgetControl)
                    .overlay {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Aurora.text2)
                    }
                    .frame(width: 26, height: 26)
                Text("Other…")
                    .font(AuroraFont.ui(12, .semibold, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text2)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tileSurface(Aurora.widgetTile.opacity(0.5), rim: Aurora.widgetOutline)
        }
        .accessibilityLabel("Other…")
    }
}
