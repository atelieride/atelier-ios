import Foundation

/// The phone's own appearance (Settings › Appearance): off, it dresses like the computer it shows; on, in the theme and
/// terminal picked here. The choices stay when it is turned off, for the next time.
public struct PhoneLook: Sendable, Hashable, Codable {
    public var customized = false
    /// The theme picked here, with its colors, so it stays whatever the computers have; nil until customized once.
    public var theme: LookTheme?
    /// Its dark companion, whose terminals Always dark borrows.
    public var darkTheme: LookTheme?
    public var terminalColors: TerminalColors = .theme
    public var terminal: TerminalLook = .phone
    /// The phone turned Terminal colors to Always dark by itself: a light theme here while the computer's terminals
    /// are dark, where Claude Code picked its colors for dark.
    public private(set) var terminalsKeptDark = false
    /// The Home Screen icon, customized or not: Aurora's, the original, until another is picked (App Review wants each
    /// change asked for, and a way back to the original).
    public var appIcon: AppIconChoice = .original

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case customized, theme, darkTheme, terminalColors, terminal, terminalsKeptDark, appIcon
    }

    /// Kept by an older build, a choice it didn't have yet is missing: that one starts at its default and the others
    /// stay.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        customized = try c.decodeIfPresent(Bool.self, forKey: .customized) ?? false
        theme = try c.decodeIfPresent(LookTheme.self, forKey: .theme)
        darkTheme = try c.decodeIfPresent(LookTheme.self, forKey: .darkTheme)
        terminalColors = try c.decodeIfPresent(TerminalColors.self, forKey: .terminalColors) ?? .theme
        terminal = try c.decodeIfPresent(TerminalLook.self, forKey: .terminal) ?? .phone
        terminalsKeptDark = try c.decodeIfPresent(Bool.self, forKey: .terminalsKeptDark) ?? false
        // A choice a later build added cases to reads as the default rather than losing the whole look.
        appIcon = (try? c.decodeIfPresent(AppIconChoice.self, forKey: .appIcon)) ?? .original
    }

    /// The theme whose icon the Home Screen shows while the phone wears `look`: the one picked, or the look's own
    /// (the computer's, or the phone's while customized) with Match theme.
    public func iconTheme(wearing look: EffectiveLook) -> String {
        switch appIcon {
        case .matchTheme: look.themeID
        case .theme(let id): id
        }
    }

    /// Turning it on starts from the look in use, the first time; after that from the phone's earlier choices.
    public mutating func setCustomized(_ on: Bool, computer: ComputerLook?) {
        if on, theme == nil {
            let current = computer?.current ?? .aurora
            theme = current
            darkTheme = computer?.theme(current.dark)
            terminalColors = computer?.terminalColors ?? .theme
            terminal = computer?.terminal ?? .phone
            terminalsKeptDark = false
        }
        customized = on
    }

    /// A theme picked here. A light one keeps terminals dark while the computer's are: Claude Code paints its own
    /// colors, chosen on the computer.
    public mutating func choose(theme picked: LookTheme, among themes: [LookTheme], computer: ComputerLook?) {
        theme = picked
        darkTheme = themes.first { $0.id == picked.dark } ?? computer?.theme(picked.dark)
        let computerDark = computer?.terminalsDark ?? true
        if picked.appearance == .light, computerDark, terminalColors == .theme {
            terminalColors = .dark
            terminalsKeptDark = true
        } else if terminalsKeptDark, picked.appearance == .dark || !computerDark {
            terminalColors = .theme
            terminalsKeptDark = false
        }
    }

    /// Terminal colors picked by hand: the phone's own choice ends.
    public mutating func setTerminalColors(_ colors: TerminalColors) {
        terminalColors = colors
        terminalsKeptDark = false
    }

    /// The themes to pick from: the computer's, then the phone's own when the computer doesn't have it; Aurora alone
    /// before any computer sent its look.
    public func themes(computer: ComputerLook?) -> [LookTheme] {
        var list = computer?.themes ?? []
        if list.isEmpty { list = [.aurora] }
        if let theme, !list.contains(where: { $0.id == theme.id }) { list.append(theme) }
        return list
    }
}

/// What the phone wears now: its interface's palette, its terminals' palette and settings.
public struct EffectiveLook: Sendable, Hashable {
    public var themeID: String
    public var themeName: String
    public var palette: ThemePalette
    public var terminalPalette: TerminalPalette
    public var terminal: TerminalLook

    public static let aurora = EffectiveLook.resolve(computer: nil, phone: PhoneLook())

    /// The phone's choices when customized, else the computer's look, else Aurora with the phone's own terminal.
    public static func resolve(computer: ComputerLook?, phone: PhoneLook) -> EffectiveLook {
        if phone.customized, let theme = phone.theme {
            return make(theme: theme, dark: phone.darkTheme, colors: phone.terminalColors, terminal: phone.terminal)
        }
        guard let computer, let theme = computer.current else {
            return make(theme: .aurora, dark: nil, colors: .theme, terminal: computer?.terminal ?? .phone)
        }
        return make(theme: theme, dark: computer.theme(theme.dark), colors: computer.terminalColors,
                    terminal: computer.terminal)
    }

    private static func make(theme: LookTheme, dark: LookTheme?, colors: TerminalColors,
                             terminal: TerminalLook) -> EffectiveLook {
        let terminalTheme = colors == .dark && theme.appearance == .light ? dark ?? .aurora : theme
        return EffectiveLook(themeID: theme.id, themeName: theme.name, palette: ThemePalette(theme: theme),
                             terminalPalette: TerminalPalette(theme: terminalTheme), terminal: terminal)
    }
}

/// Where looks are kept: each computer's last one (so the phone dresses like it offline too) and the phone's own.
public struct LookCache: @unchecked Sendable {
    private let defaults: UserDefaults
    static let phoneKey = "look.phone"

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    private static func key(_ computer: UUID) -> String { "look.computer.\(computer.uuidString)" }

    public func look(for computer: UUID) -> ComputerLook? {
        defaults.data(forKey: Self.key(computer)).flatMap { try? JSONDecoder().decode(ComputerLook.self, from: $0) }
    }

    public func save(_ look: ComputerLook, for computer: UUID) {
        guard let data = try? JSONEncoder().encode(look) else { return }
        defaults.set(data, forKey: Self.key(computer))
    }

    public func forget(_ computer: UUID) {
        defaults.removeObject(forKey: Self.key(computer))
    }

    public var phone: PhoneLook {
        get { defaults.data(forKey: Self.phoneKey).flatMap { try? JSONDecoder().decode(PhoneLook.self, from: $0) } ?? PhoneLook() }
        nonmutating set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.phoneKey) }
    }
}
