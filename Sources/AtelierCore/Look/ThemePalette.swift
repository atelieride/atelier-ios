import Foundation

/// The colors the phone's interface is drawn in, from one theme's tokens: Aurora's own for any token the theme lacks.
public struct ThemePalette: Sendable, Hashable, Codable {
    public var appearance: ThemeAppearance
    public var bg0, bg1, bg2, bg3, bgFloat: RGBA
    /// A selected row's background: a tint of the theme's violet, or a neutral step on Ink and Paper.
    public var bgSel: RGBA
    public var line, lineSoft, lineStrong: RGBA
    public var text, text2, text3, text4, textError, link: RGBA
    public var violet, violetSoft, violetLight, pink, onBrand: RGBA
    /// The theme's one solid fill (buttons, bars, the mark): not always the middle of violet and pink (Ember's is
    /// its orange alone).
    public var brand: RGBA
    public var waiting, working, done, error: RGBA
    /// A state chip's text on its own soft fill: the theme's bright ANSI blue and green, the lighter tints on a dark
    /// theme and the readable ones on a light theme.
    public var workingSoft, doneSoft: RGBA
    public var worktree, worktreeText: RGBA
    /// The darkest shade of the theme, for shadows and backdrops.
    public var abyss: RGBA
    /// Workspace, activity and project window colors `ws-1…12`.
    public var workspace: [RGBA]
    /// Account colors `person-1…8`.
    public var person: [RGBA]

    /// Each color and the token it is read from. `workingSoft` and `doneSoft` read the bright ANSI blue and green.
    /// Never written: key paths just aren't Sendable.
    nonisolated(unsafe) static let tokens: [(String, WritableKeyPath<ThemePalette, RGBA>)] = [
        ("bg-0", \.bg0), ("bg-1", \.bg1), ("bg-2", \.bg2), ("bg-3", \.bg3), ("bg-float", \.bgFloat),
        ("bg-sel", \.bgSel), ("line", \.line), ("line-soft", \.lineSoft), ("line-strong", \.lineStrong),
        ("text", \.text), ("text-2", \.text2), ("text-3", \.text3), ("text-4", \.text4), ("text-error", \.textError),
        ("link", \.link), ("violet", \.violet), ("violet-soft", \.violetSoft), ("violet-light", \.violetLight),
        ("pink", \.pink), ("brand", \.brand), ("on-brand", \.onBrand), ("waiting", \.waiting), ("working", \.working),
        ("done", \.done),
        ("error", \.error), ("ansi-12", \.workingSoft), ("ansi-10", \.doneSoft), ("worktree", \.worktree),
        ("worktree-text", \.worktreeText), ("abyss", \.abyss),
    ]

    public init(theme: LookTheme) {
        self = .aurora
        appearance = theme.appearance
        for (token, path) in Self.tokens {
            if let color = theme.colors[token] { self[keyPath: path] = color }
        }
        // A computer from before these two tokens: Atelier's own default rules, from this theme's pair rather than
        // Aurora's fill.
        if theme.colors["brand"] == nil { brand = violet.mixed(with: pink) }
        if theme.colors["bg-sel"] == nil { bgSel = violet.opacity(0.12) }
        workspace = (1...Palette.placeCount).map { theme.colors["ws-\($0)"] ?? Self.aurora.workspace[$0 - 1] }
        person = (1...Palette.personCount).map { theme.colors["person-\($0)"] ?? Self.aurora.person[$0 - 1] }
    }

    private init(appearance: ThemeAppearance, _ c: [String: UInt32], bgFloat: RGBA, bgSel: RGBA, workspace: [UInt32],
                 person: [UInt32]) {
        func at(_ token: String) -> RGBA { RGBA(c[token]!) }
        self.appearance = appearance
        bg0 = at("bg-0"); bg1 = at("bg-1"); bg2 = at("bg-2"); bg3 = at("bg-3"); self.bgFloat = bgFloat
        self.bgSel = bgSel
        line = at("line"); lineSoft = at("line-soft"); lineStrong = at("line-strong")
        text = at("text"); text2 = at("text-2"); text3 = at("text-3"); text4 = at("text-4")
        textError = at("text-error"); link = at("link")
        violet = at("violet"); violetSoft = at("violet-soft"); violetLight = at("violet-light"); pink = at("pink")
        brand = at("brand"); onBrand = at("on-brand")
        waiting = at("waiting"); working = at("working"); done = at("done"); error = at("error")
        workingSoft = at("ansi-12"); doneSoft = at("ansi-10")
        worktree = at("worktree"); worktreeText = at("worktree-text"); abyss = at("abyss")
        self.workspace = workspace.map { RGBA($0) }
        self.person = person.map { RGBA($0) }
    }

    /// Aurora, Atelier's default theme, as Atelier resolves its tokens: built in, for pairing and for computers that
    /// send no look.
    public static let aurora = ThemePalette(
        appearance: .dark,
        [
            "bg-0": 0x08080F, "bg-1": 0x0D0D18, "bg-2": 0x10101C, "bg-3": 0x1B1B2E,
            "line": 0x22223A, "line-soft": 0x1A1A2C, "line-strong": 0x2E2E4A,
            "text": 0xEEEDFF, "text-2": 0xC9C7E6, "text-3": 0xA3A1C4, "text-4": 0x646285, "text-error": 0xFDA4AF,
            "link": 0xA5B4FC, "violet": 0x8B5CF6, "violet-soft": 0xA78BFA, "violet-light": 0xC4B5FD, "pink": 0xEC4899,
            "brand": 0xBC52C8, "on-brand": 0xFFFFFF, "waiting": 0xFBBF24, "working": 0x60A5FA, "done": 0x34D399, "error": 0xFB7185,
            "ansi-12": 0x93C5FD, "ansi-10": 0x6EE7B7, "worktree": 0x4FC3D9, "worktree-text": 0xBFEFF7,
            "abyss": 0x04040A,
        ],
        bgFloat: RGBA(0x121220, alpha: 0xDB),
        bgSel: RGBA(0x8B5CF6, alpha: 0x1F),
        workspace: [0x9A73FE, 0x4BEFD1, 0xB4F662, 0xFCB6F1, 0x81ADFF, 0xDF8104, 0x0BA1B4, 0xE8519D,
                    0xFE908A, 0xE2C328, 0x53A950, 0x85786B],
        person: [0xB794F6, 0x4FC3D9, 0xF28FAD, 0xA3D977, 0xF2A766, 0x7CC4FF, 0xE8A0E8, 0xE6D06E])
}

/// A terminal's colors, from one theme's `term-*` and `ansi-*` tokens, as Atelier's terminals take them.
public struct TerminalPalette: Sendable, Hashable, Codable {
    /// Light terminals hold a program's colors to a minimum contrast, as Atelier's do.
    public var appearance: ThemeAppearance
    public var background, foreground, cursor, selection: RGBA
    /// Black, red, green, yellow, blue, magenta, cyan, white, then their bright ones.
    public var ansi: [RGBA]

    nonisolated(unsafe) static let tokens: [(String, WritableKeyPath<TerminalPalette, RGBA>)] = [
        ("term-bg", \.background), ("term-fg", \.foreground), ("term-cursor", \.cursor), ("term-sel", \.selection),
    ]

    public init(theme: LookTheme) {
        self = .aurora
        appearance = theme.appearance
        for (token, path) in Self.tokens {
            if let color = theme.colors[token] { self[keyPath: path] = color }
        }
        ansi = (0..<16).map { theme.colors["ansi-\($0)"] ?? Self.aurora.ansi[$0] }
    }

    init(appearance: ThemeAppearance, background: RGBA, foreground: RGBA, cursor: RGBA, selection: RGBA, ansi: [RGBA]) {
        self.appearance = appearance
        self.background = background
        self.foreground = foreground
        self.cursor = cursor
        self.selection = selection
        self.ansi = ansi
    }

    public static let aurora = TerminalPalette(
        appearance: .dark, background: RGBA(0x10101C), foreground: RGBA(0xE4E2F7), cursor: RGBA(0xC4B5FD),
        selection: RGBA(0x8B5CF6, alpha: 0x59),
        ansi: [0x24243A, 0xFB7185, 0x34D399, 0xFBBF24, 0x60A5FA, 0xC084FC, 0x22D3EE, 0xC9C7E6,
               0x7E7CA3, 0xFDA4AF, 0x6EE7B7, 0xFDE68A, 0x93C5FD, 0xF0ABFC, 0x67E8F9, 0xF5F4FF].map { RGBA($0) })
}

extension LookTheme {
    /// Aurora as a theme a computer would send: what the phone offers when no computer has sent its own.
    public static let aurora: LookTheme = {
        var colors: [String: RGBA] = [:]
        let palette = ThemePalette.aurora
        for (token, path) in ThemePalette.tokens { colors[token] = palette[keyPath: path] }
        for (i, color) in palette.workspace.enumerated() { colors["ws-\(i + 1)"] = color }
        for (i, color) in palette.person.enumerated() { colors["person-\(i + 1)"] = color }
        let terminal = TerminalPalette.aurora
        for (token, path) in TerminalPalette.tokens { colors[token] = terminal[keyPath: path] }
        for (i, color) in terminal.ansi.enumerated() where colors["ansi-\(i)"] == nil { colors["ansi-\(i)"] = color }
        return LookTheme(id: "aurora", name: "Aurora", appearance: .dark, dark: "aurora", colors: colors)
    }()
}
