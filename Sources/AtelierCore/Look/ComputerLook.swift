import Foundation

/// A finished color as a computer sends it: `#RRGGBB`, or `#RRGGBBAA` when it isn't opaque.
public struct RGBA: Sendable, Hashable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    public var alpha: UInt8

    public init(_ rgb: UInt32, alpha: UInt8 = 0xFF) {
        red = UInt8((rgb >> 16) & 0xFF)
        green = UInt8((rgb >> 8) & 0xFF)
        blue = UInt8(rgb & 0xFF)
        self.alpha = alpha
    }

    public init?(hex: String) {
        guard hex.first == "#", hex.count == 7 || hex.count == 9,
              let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        if hex.count == 7 {
            self.init(value)
        } else {
            self.init(value >> 8, alpha: UInt8(value & 0xFF))
        }
    }

    public var hex: String {
        alpha == 0xFF ? String(format: "#%02X%02X%02X", red, green, blue)
            : String(format: "#%02X%02X%02X%02X", red, green, blue, alpha)
    }

    /// The same color at another opacity (0…1).
    public func opacity(_ value: Double) -> RGBA {
        var copy = self
        copy.alpha = UInt8((max(0, min(1, value)) * 255).rounded())
        return copy
    }

    /// CSS's `color-mix(in srgb, self p, other)`: premultiplied by alpha, as Atelier resolves its tokens.
    public func mixed(with other: RGBA, _ p: Double = 0.5) -> RGBA {
        let a = Double(alpha) / 255, b = Double(other.alpha) / 255
        let mixedAlpha = a * p + b * (1 - p)
        guard mixedAlpha > 0 else { return RGBA(0, alpha: 0) }
        func channel(_ x: UInt8, _ y: UInt8) -> UInt32 {
            UInt32(max(0, min(255, ((Double(x) * a * p + Double(y) * b * (1 - p)) / mixedAlpha).rounded())))
        }
        return RGBA(channel(red, other.red) << 16 | channel(green, other.green) << 8 | channel(blue, other.blue),
                    alpha: UInt8((mixedAlpha * 255).rounded()))
    }
}

extension RGBA: Codable {
    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let color = RGBA(hex: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a color"))
        }
        self = color
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(hex)
    }
}

public enum ThemeAppearance: String, Sendable, Hashable, Codable {
    case dark, light
}

/// Settings › Appearance › Terminal colors: follow the theme, or keep a light theme's terminals dark.
public enum TerminalColors: String, Sendable, Hashable, Codable {
    case theme, dark
}

public enum CursorShape: String, Sendable, Hashable, Codable, CaseIterable {
    case bar, block, underline
}

/// How terminals look: Atelier's Settings › Terminal, or the phone's own.
public struct TerminalLook: Sendable, Hashable {
    /// A font family name, as Atelier's settings name it ("JetBrains Mono", "Menlo"…).
    public var font: String
    /// Points, 10…24.
    public var size: Int
    /// A multiple of the font's own line, 1…1.6.
    public var lineHeight: Double
    public var cursor: CursorShape
    public var blink: Bool

    public static let sizes = 10...24
    public static let lineHeights = 1.0...1.6
    public static let lineHeightStep = 0.05

    /// The phone's terminal before it heard of any computer's: what it always was.
    public static let phone = TerminalLook(font: TerminalFonts.bundled, size: 13, lineHeight: 1, cursor: .block, blink: false)

    public init(font: String, size: Int, lineHeight: Double, cursor: CursorShape, blink: Bool) {
        self.font = font
        self.size = min(max(size, Self.sizes.lowerBound), Self.sizes.upperBound)
        self.lineHeight = Self.clampLineHeight(lineHeight)
        self.cursor = cursor
        self.blink = blink
    }

    /// Within 1…1.6, on the 0.05 steps Settings offers.
    public static func clampLineHeight(_ value: Double) -> Double {
        let clamped = min(max(value, lineHeights.lowerBound), lineHeights.upperBound)
        // Divided last, so 1.2 stays 1.2 rather than 24 × 0.05.
        return (clamped / lineHeightStep).rounded() / (1 / lineHeightStep)
    }
}

extension TerminalLook: Codable {
    private enum Key: String, CodingKey { case font, size, lineHeight, cursor, blink }

    /// Each field on its own: one this version can't read takes the phone's own value.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let phone = Self.phone
        let font = (try? c.decodeIfPresent(String.self, forKey: .font)).flatMap { $0 }
        self.init(font: font.flatMap { $0.isEmpty ? nil : $0 } ?? phone.font,
                  size: (try? c.decodeIfPresent(Int.self, forKey: .size)).flatMap { $0 } ?? phone.size,
                  lineHeight: (try? c.decodeIfPresent(Double.self, forKey: .lineHeight)).flatMap { $0 } ?? phone.lineHeight,
                  cursor: (try? c.decodeIfPresent(CursorShape.self, forKey: .cursor)).flatMap { $0 } ?? phone.cursor,
                  blink: (try? c.decodeIfPresent(Bool.self, forKey: .blink)).flatMap { $0 } ?? phone.blink)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(font, forKey: .font)
        try c.encode(size, forKey: .size)
        try c.encode(lineHeight, forKey: .lineHeight)
        try c.encode(cursor, forKey: .cursor)
        try c.encode(blink, forKey: .blink)
    }
}

/// One of Atelier's themes with its colors finished (protocol §6.1 `Theme`): tokens by name, without their `--`.
public struct LookTheme: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var appearance: ThemeAppearance
    /// The dark theme whose terminals Always dark borrows (the theme itself when dark).
    public var dark: String
    public var colors: [String: RGBA]

    public init(id: String, name: String, appearance: ThemeAppearance, dark: String, colors: [String: RGBA]) {
        self.id = id
        self.name = name
        self.appearance = appearance
        self.dark = dark
        self.colors = colors
    }
}

extension LookTheme: Codable {
    private enum Key: String, CodingKey { case id, name, appearance, dark, colors }

    /// Colors it can't read are left out, not the whole theme.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        appearance = try c.decode(ThemeAppearance.self, forKey: .appearance)
        dark = (try? c.decodeIfPresent(String.self, forKey: .dark)).flatMap { $0 } ?? id
        let raw = (try? c.decodeIfPresent([String: String].self, forKey: .colors)).flatMap { $0 } ?? [:]
        colors = raw.compactMapValues(RGBA.init(hex:))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(appearance, forKey: .appearance)
        try c.encode(dark, forKey: .dark)
        try c.encode(colors.mapValues(\.hex), forKey: .colors)
    }
}

/// How Atelier looks on a computer (protocol §6.1 `look`): the theme it wears, its terminals, and every theme it has.
public struct ComputerLook: Sendable, Hashable {
    public var theme: String
    public var terminalColors: TerminalColors
    public var terminal: TerminalLook
    public var themes: [LookTheme]

    public init(theme: String, terminalColors: TerminalColors, terminal: TerminalLook, themes: [LookTheme]) {
        self.theme = theme
        self.terminalColors = terminalColors
        self.terminal = terminal
        self.themes = themes
    }

    /// The theme in use; nil when the computer doesn't list it.
    public var current: LookTheme? { theme(theme) }

    public func theme(_ id: String) -> LookTheme? { themes.first { $0.id == id } }

    /// Whether this computer's terminals are dark: the colors Claude Code picked there were picked for dark.
    public var terminalsDark: Bool {
        guard let current else { return true }
        return current.appearance == .dark || terminalColors == .dark
    }
}

extension ComputerLook: Codable {
    private enum Key: String, CodingKey { case theme, terminalColors, terminal, themes }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        theme = try c.decode(String.self, forKey: .theme)
        terminalColors = (try? c.decodeIfPresent(TerminalColors.self, forKey: .terminalColors)).flatMap { $0 } ?? .theme
        terminal = (try? c.decodeIfPresent(TerminalLook.self, forKey: .terminal)).flatMap { $0 } ?? .phone
        themes = (try? c.decodeIfPresent(Lossy<LookTheme>.self, forKey: .themes))?.items ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(theme, forKey: .theme)
        try c.encode(terminalColors, forKey: .terminalColors)
        try c.encode(terminal, forKey: .terminal)
        try c.encode(themes, forKey: .themes)
    }
}

/// The terminal fonts a phone can show: JetBrains Mono comes with the app, the others with iOS.
public enum TerminalFonts {
    public static let bundled = "JetBrains Mono"
    public static let system = "SF Mono"
    public static let phone = [bundled, system, "Menlo", "Courier New"]

    /// The family a terminal uses for a font named on a computer: itself when this phone has it, else JetBrains Mono,
    /// as Atelier does for a font that isn't installed.
    public static func family(_ name: String, installed: (String) -> Bool) -> String {
        phone.contains(name) || installed(name) ? name : bundled
    }
}
