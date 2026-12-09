import AtelierCore
import SwiftUI
import UIKit

/// Aurora, Atelier's design system: the tokens of the desktop app's theme.css. They read the look the app wears now
/// (`LiveLook`): Aurora's own colors until a computer sends its look, then that look's or the phone's own. The raw
/// values live in AtelierCore (`ThemePalette.aurora`) and in the looks computers send.
enum Aurora {
    private static var c: LiveLook.Colors { LiveLook.shared.colors }

    // Backgrounds, darkest first on a dark theme (lightest first on a light one).
    static var bg0: Color { c.bg0 }
    static var bg1: Color { c.bg1 }
    static var bg2: Color { c.bg2 }
    static var bg3: Color { c.bg3 }
    static var bgFloat: Color { c.bgFloat }

    static var line: Color { c.line }
    static var lineSoft: Color { c.lineSoft }
    static var lineStrong: Color { c.lineStrong }

    static var text: Color { c.text }
    static var text2: Color { c.text2 }
    static var text3: Color { c.text3 }
    static var text4: Color { c.text4 }
    static var textError: Color { c.textError }
    static var link: Color { c.link }

    /// The theme's pair: violet and pink in Aurora (`--violet`, `--pink`), and its softer and lighter accents
    /// (darker ones on a light theme, where they must read on white). Fills take `brand`, not the pair.
    static var violet: Color { c.violet }
    static var violetSoft: Color { c.violetSoft }
    static var violetLight: Color { c.violetLight }
    static var pink: Color { c.pink }

    // Session states.
    static var waiting: Color { c.waiting }
    static var working: Color { c.working }
    static var done: Color { c.done }
    static var error: Color { c.error }
    /// The tints of working and done for a state chip's text on its own soft fill.
    static var workingSoft: Color { c.workingSoft }
    static var doneSoft: Color { c.doneSoft }

    /// Whether the theme worn is a light one.
    static var isLight: Bool { c.light }

    /// A veil over the background in the text's color: white on a dark theme, ink on a light one.
    static func veil(_ opacity: Double) -> Color { c.text.opacity(opacity) }

    /// Workspace, activity and project window colors `--ws-1…12`.
    static var workspace: [Color] { c.workspace }

    static func projectColor(_ index: Int?) -> Color {
        guard let index, (1...Palette.placeCount).contains(index) else { return text4 }
        return workspace[index - 1]
    }

    /// A window's head band, as the window's header on the computer: its project's color at 11 %, a little stronger
    /// than an activity's band (8 %), which wraps rows as well.
    static func windowBand(_ index: Int?) -> Color {
        projectColor(index).opacity(0.11)
    }

    /// A window's name on its band: 35 % of the way to its project's color (the desktop's `.project-name`); the
    /// plain text color for a window with none.
    static func windowName(_ index: Int?) -> Color {
        guard let index, (1...Palette.placeCount).contains(index) else { return text }
        return c.windowName[index - 1]
    }

    /// A project's name off the list (sheets, a session's header), the only sign of its project: 60 % of the way to
    /// its color, stronger than a window's name since no band carries the color. No dot beside it: dots are states.
    /// A project with no color (project colors off on the computer) takes `plain`, the tone its place gives text
    /// (the plain text color by default), so it never shouts louder than the line it sits on.
    static func projectName(_ index: Int?, else plain: Color? = nil) -> Color {
        guard let index, (1...Palette.placeCount).contains(index) else { return plain ?? text }
        return c.projectName[index - 1]
    }

    /// The Move swipe action: the blue of `--ws-5`, apart from Rename's violet and Close's rose.
    static var move: Color { workspace[4] }

    /// Account colors `--person-1…8`.
    static var person: [Color] { c.person }

    static func personColor(_ index: Int?) -> Color {
        guard let index, (1...Palette.personCount).contains(index) else { return text3 }
        return person[index - 1]
    }

    /// A session's own color (`#RRGGBB` from the host); the soft violet when it has none.
    static func sessionColor(_ hex: String?) -> Color {
        guard let hex, let rgb = RGB(hex: hex) else { return violetSoft }
        return Color(hex: rgb.value)
    }

    /// A usage window's tone: the soft violet while there is headroom, then amber from 80%, rose from 95%.
    static func usageTone(_ pct: Double) -> Color {
        pct >= 95 ? error : pct >= 80 ? waiting : violetSoft
    }

    /// A linked git worktree: its glyph (`--worktree`) and its name (`--worktree-text`).
    static var worktree: Color { c.worktree }
    static var worktreeText: Color { c.worktreeText }

    /// The selected row's background (`--bg-sel`): a flat tint, or a neutral step on Ink and Paper.
    static var selection: Color { c.bgSel }

    /// The dot of a connection's state: green online, amber on the way, rose a problem, grey paused.
    static func connection(_ tone: ConnectionTone) -> Color {
        switch tone {
        case .online: done
        case .busy: waiting
        case .problem: error
        case .paused: text4
        }
    }

    /// The words of a connection's state, in its tone (rose text in its lighter tint).
    static func connectionText(_ tone: ConnectionTone) -> Color {
        switch tone {
        case .online: done
        case .busy: waiting
        case .problem: textError
        case .paused: text3
        }
    }

    /// The context ring: the soft violet, amber from 80%.
    static func contextTone(_ pct: Double) -> Color {
        pct >= 80 ? waiting : violetSoft
    }

    /// The theme's one solid fill (`--brand`), as the computer's window paints buttons, bars and the mark; their
    /// glows take it too. The gradient is the app icon's alone.
    static var brand: Color { c.brand }

    /// Text and glyphs on the brand fill (`--on-brand`).
    static var onBrand: Color { c.onBrand }
    /// Shadows and backdrops: the theme's deepest shade, stronger on a dark theme.
    static func shade(_ opacity: Double) -> Color { c.abyss.opacity(c.light ? opacity * 0.4 : opacity) }

    // Widgets: their own background whatever the wallpaper, and veils over it in the text's color.
    /// The theme's backgrounds at 165°, bg-3 to bg-1.
    static var widgetBackground: LinearGradient {
        LinearGradient(stops: [.init(color: bg3, location: 0), .init(color: bg1, location: 0.8)],
                       startPoint: UnitPoint(x: 0.37, y: 0), endPoint: UnitPoint(x: 0.63, y: 1))
    }
    /// The hairline round a widget no state tints.
    static var widgetRim: Color { veil(0.07) }
    /// The line between a widget's count and the first in line.
    static var widgetDivider: Color { veil(0.09) }
    /// Quiet controls on a widget (Deny, the arrow's disc) and empty tracks.
    static var widgetControl: Color { veil(0.08) }
    /// A shortcut's tile on a widget, and the outline of the one that asks instead (Other…).
    static var widgetTile: Color { veil(0.05) }
    static var widgetOutline: Color { veil(0.10) }
    /// The well a request sits in.
    static var widgetWell: Color { c.light ? bg2.opacity(0.7) : bg0.opacity(0.45) }
    /// Under a widget in the gallery, as the Home Screen lifts it.
    static var widgetShadow: Color { shade(0.6) }
    /// The Home Screen's corner radius for widgets (the system clips real ones itself).
    static let widgetRadius: CGFloat = 22
    /// The Debug gallery's Lock Screen: a dark wallpaper, indigo at the top to night at the bottom, and its faded clock.
    /// The Lock Screen is the system's, whatever the theme.
    static let lockWallpaperTop = Color(hex: 0x17143A)
    static let lockWallpaperBottom = Color(hex: 0x0A0A14)
    static let lockClock = Color.white.opacity(0.28)
    /// The disc or panel behind a Lock Screen widget there: the system draws its own on the Lock Screen
    /// (`AccessoryWidgetBackground`), which draws nothing in the app.
    static let lockPanel = Color.white.opacity(0.10)

    // Shape.
    static let radiusSmall: CGFloat = 6
    static let radius: CGFloat = 10
    static let radiusLarge: CGFloat = 14
    /// The conversation's answer cards and the prompt bubble.
    static let radiusSheet: CGFloat = 18
    /// The conversation's tool, question and task cards.
    static let radiusCard: CGFloat = 12
    /// A box inside a card or a reply: a diff, a detail, a table.
    static let radiusInset: CGFloat = 8
    /// Inline code's box in a reply.
    static let radiusCode: CGFloat = 5

    // Motion: --ease with --t-fast/med/slow.
    static let fast = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.12)
    static let medium = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.18)
    static let slow = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.24)

    static func state(_ state: SessionState) -> Color {
        switch state {
        case .running: working
        case .waiting: waiting
        case .done: done
        case .error: error
        case .idle, .unknown: text4
        }
    }

    static func label(_ state: SessionState) -> String {
        switch state {
        case .running: "working"
        case .waiting: "waiting for you"
        case .done: "done"
        case .error: "error"
        case .idle, .unknown: "ready"
        }
    }
}

/// Instrument Sans for the UI, JetBrains Mono (the no-ligatures cut) for codes, numbers and the terminal. Both scale
/// with Dynamic Type.
enum AuroraFont {
    enum Weight { case regular, medium, semibold, bold }

    static func ui(_ size: CGFloat, _ weight: Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(uiName(weight), size: size, relativeTo: style)
    }

    static func uiName(_ weight: Weight) -> String {
        switch weight {
        case .regular: "InstrumentSans-Regular"
        case .medium: "InstrumentSans-Medium"
        case .semibold: "InstrumentSans-SemiBold"
        case .bold: "InstrumentSans-Bold"
        }
    }

    static func mono(_ size: CGFloat, _ weight: Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(monoName(weight), size: size, relativeTo: style)
    }

    static func monoName(_ weight: Weight) -> String {
        switch weight {
        case .regular: "JetBrainsMonoNL-Regular"
        case .medium, .semibold: "JetBrainsMonoNL-Medium"
        case .bold: "JetBrainsMonoNL-Bold"
        }
    }

    /// Section labels: 10.5 pt uppercase with letter-spacing in Atelier; a touch larger on a phone.
    static let sectionLabel = ui(11.5, .semibold, relativeTo: .caption)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
