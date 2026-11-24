import AtelierCore
import SwiftUI
import UIKit

/// Aurora, Atelier's design system: the tokens of the desktop app's theme.css. Raw values live only here.
enum Aurora {
    // Indigo night backgrounds, darkest first.
    static let bg0 = Color(hex: 0x08080F)
    static let bg1 = Color(hex: 0x0D0D18)
    static let bg2 = Color(hex: 0x10101C)
    static let bg3 = Color(hex: 0x1B1B2E)
    static let bgFloat = Color(red: 18 / 255, green: 18 / 255, blue: 32 / 255).opacity(0.86)

    static let line = Color(hex: 0x22223A)
    static let lineSoft = Color(hex: 0x1A1A2C)
    static let lineStrong = Color(hex: 0x2E2E4A)

    static let text = Color(hex: 0xEEEDFF)
    static let text2 = Color(hex: 0xC9C7E6)
    static let text3 = Color(hex: 0xA3A1C4)
    static let text4 = Color(hex: 0x646285)
    static let textError = Color(hex: 0xFDA4AF)
    static let link = Color(hex: 0xA5B4FC)

    static let violet = Color(hex: 0x8B5CF6)
    static let violetSoft = Color(hex: 0xA78BFA)
    static let violetLight = Color(hex: 0xC4B5FD)
    static let pink = Color(hex: 0xEC4899)

    // Session states.
    static let waiting = Color(hex: 0xFBBF24)
    static let working = Color(hex: 0x60A5FA)
    static let done = Color(hex: 0x34D399)
    static let error = Color(hex: 0xFB7185)
    /// The lighter tints of working and done: a state chip's text on its own soft fill.
    static let workingSoft = Color(hex: 0x93C5FD)
    static let doneSoft = Color(hex: 0x6EE7B7)

    /// Project window colors `--ws-1…8`.
    static let workspace: [Color] = [0xA78BFA, 0x5EEAD4, 0xBEF264, 0xE8A0E8, 0x818CF8, 0xFDBA74, 0x7DD3FC, 0xFDA4AF]
        .map { Color(hex: $0) }

    static func projectColor(_ index: Int?) -> Color {
        guard let index, (1...8).contains(index) else { return text4 }
        return workspace[index - 1]
    }

    /// The Move swipe action: the indigo of `--ws-5`, apart from Rename's violet and Close's rose.
    static let move = workspace[4]

    /// Account colors `--person-1…8`.
    static let person: [Color] = [0xB794F6, 0x4FC3D9, 0xF28FAD, 0xA3D977, 0xF2A766, 0x7CC4FF, 0xE8A0E8, 0xE6D06E]
        .map { Color(hex: $0) }

    static func personColor(_ index: Int?) -> Color {
        guard let index, (1...8).contains(index) else { return text3 }
        return person[index - 1]
    }

    /// A session's own color (`#RRGGBB` from the host); violet when it has none.
    static func sessionColor(_ hex: String?) -> Color {
        guard let hex, let rgb = RGB(hex: hex) else { return violetSoft }
        return Color(hex: rgb.value)
    }

    /// A usage window's tone: violet while there is headroom, then amber from 80%, rose from 95%.
    static func usageTone(_ pct: Double) -> Color {
        pct >= 95 ? error : pct >= 80 ? waiting : violetSoft
    }

    /// A linked git worktree: its glyph (`--worktree`) and its name (`--worktree-text`).
    static let worktree = Color(hex: 0x4FC3D9)
    static let worktreeText = Color(hex: 0xBFEFF7)

    /// The selected row's wash (`--bg-sel`): violet at 18% to pink at 6%.
    static let selection = LinearGradient(colors: [violet.opacity(0.18), pink.opacity(0.06)], startPoint: .leading,
                                          endPoint: .trailing)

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

    /// The context ring: violet, amber from 80%.
    static func contextTone(_ pct: Double) -> Color {
        pct >= 80 ? waiting : violetSoft
    }

    /// The brand gradient, violet to pink at 135°.
    static let brand = LinearGradient(colors: [violet, pink], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let brandHorizontal = LinearGradient(colors: [violet, pink], startPoint: .leading, endPoint: .trailing)

    /// Text and glyphs on the brand gradient.
    static let onBrand = Color.white

    // Widgets: their own background whatever the wallpaper, and white veils over it.
    /// Indigo night at 165°, bg-3 to bg-1.
    static let widgetBackground = LinearGradient(
        stops: [.init(color: bg3, location: 0), .init(color: bg1, location: 0.8)],
        startPoint: UnitPoint(x: 0.37, y: 0), endPoint: UnitPoint(x: 0.63, y: 1))
    /// The hairline round a widget no state tints.
    static let widgetRim = Color.white.opacity(0.07)
    /// The line between a widget's count and the first in line.
    static let widgetDivider = Color.white.opacity(0.09)
    /// Quiet controls on a widget (Deny, the arrow's disc) and empty tracks.
    static let widgetControl = Color.white.opacity(0.08)
    /// A shortcut's tile on a widget, and the outline of the one that asks instead (Other…).
    static let widgetTile = Color.white.opacity(0.05)
    static let widgetOutline = Color.white.opacity(0.10)
    /// The well a request sits in.
    static let widgetWell = bg0.opacity(0.45)
    /// Under a widget in the gallery, as the Home Screen lifts it.
    static let widgetShadow = bg0.opacity(0.6)
    /// The Home Screen's corner radius for widgets (the system clips real ones itself).
    static let widgetRadius: CGFloat = 22
    /// The Debug gallery's Lock Screen: a dark wallpaper, indigo at the top to night at the bottom, and its faded clock.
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
        let name = switch weight {
        case .regular: "InstrumentSans-Regular"
        case .medium: "InstrumentSans-Medium"
        case .semibold: "InstrumentSans-SemiBold"
        case .bold: "InstrumentSans-Bold"
        }
        return .custom(name, size: size, relativeTo: style)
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
