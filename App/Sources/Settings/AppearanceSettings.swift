import AtelierCore
import SwiftUI

/// Settings › Appearance: off, the phone dresses like the computer shown; on, it wears the theme and terminal picked
/// here. Every change shows at once.
struct AppearanceSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let phone = model.phoneLook
        // Menu pickers keep the accent they were made with: made again for each theme, they take its own.
        let theme = LiveLook.shared.look.themeID
        Section {
            // Customized or not, and only in a build that ships the themes' icons.
            if !AppIcons.main.alternates.isEmpty {
                NavigationLink {
                    AppIconPicker()
                } label: {
                    LabeledContent("App icon", value: AppIconPicker.name(of: phone.appIcon))
                }
                .accessibilityIdentifier("look-app-icon")
                .listRowBackground(Aurora.bg2)
            }
            Toggle("Customize on this \(UIDevice.current.model)", isOn: Binding(
                get: { phone.customized },
                set: { on in model.changePhoneLook { $0.setCustomized(on, computer: $1) } }))
                .tint(Aurora.violet)
                .accessibilityIdentifier("look-customize")
                .listRowBackground(Aurora.bg2)
            if phone.customized {
                NavigationLink {
                    ThemePicker()
                } label: {
                    LabeledContent("Theme", value: phone.theme?.name ?? LookTheme.aurora.name)
                }
                .accessibilityIdentifier("look-theme")
                .listRowBackground(Aurora.bg2)
                if phone.theme?.appearance == .light {
                    Picker("Terminal colors", selection: Binding(
                        get: { phone.terminalColors },
                        set: { colors in model.changePhoneLook { phone, _ in phone.setTerminalColors(colors) } })) {
                        Text("Follow theme").tag(TerminalColors.theme)
                        Text("Always dark").tag(TerminalColors.dark)
                    }
                    .id(theme)
                    .accessibilityIdentifier("look-terminal-colors")
                    .listRowBackground(Aurora.bg2)
                }
                Picker("Font", selection: font) {
                    ForEach(TerminalFonts.phone, id: \.self) { family in
                        Text(family).tag(family)
                    }
                }
                .id(theme)
                .accessibilityIdentifier("look-font")
                .listRowBackground(Aurora.bg2)
                Stepper(value: terminal(\.size), in: TerminalLook.sizes) {
                    LabeledContent("Font size", value: "\(phone.terminal.size) pt")
                }
                .accessibilityIdentifier("look-font-size")
                .listRowBackground(Aurora.bg2)
                Stepper(value: terminal(\.lineHeight), in: TerminalLook.lineHeights, step: TerminalLook.lineHeightStep) {
                    LabeledContent("Line height", value: phone.terminal.lineHeight.formatted(.number.precision(.fractionLength(2))))
                }
                .accessibilityIdentifier("look-line-height")
                .listRowBackground(Aurora.bg2)
                Picker("Cursor", selection: terminal(\.cursor)) {
                    Text("Bar").tag(CursorShape.bar)
                    Text("Block").tag(CursorShape.block)
                    Text("Underline").tag(CursorShape.underline)
                }
                .id(theme)
                .accessibilityIdentifier("look-cursor")
                .listRowBackground(Aurora.bg2)
                Toggle("Blinking cursor", isOn: terminal(\.blink))
                    .tint(Aurora.violet)
                    .accessibilityIdentifier("look-blink")
                    .listRowBackground(Aurora.bg2)
            }
        } header: {
            Text("Appearance").sectionLabelStyle()
        } footer: {
            Text(footer)
                .accessibilityIdentifier("look-footer")
        }
    }

    /// The font, as the family the terminal really uses: a computer's font this phone hasn't got is JetBrains Mono.
    private var font: Binding<String> {
        Binding(
            get: { TerminalFonts.family(model.phoneLook.terminal.font) { !UIFont.fontNames(forFamilyName: $0).isEmpty } },
            set: { family in model.changePhoneLook { phone, _ in phone.terminal.font = family } })
    }

    /// One of the terminal's settings, written back into the phone's look.
    private func terminal<Value>(_ path: WritableKeyPath<TerminalLook, Value>) -> Binding<Value> {
        Binding(
            get: { model.phoneLook.terminal[keyPath: path] },
            set: { value in
                model.changePhoneLook { phone, _ in
                    var terminal = phone.terminal
                    terminal[keyPath: path] = value
                    // Through the initializer, so sizes and line heights stay in range and on their steps.
                    phone.terminal = TerminalLook(font: terminal.font, size: terminal.size, lineHeight: terminal.lineHeight,
                                                  cursor: terminal.cursor, blink: terminal.blink)
                }
            })
    }

    private var footer: String {
        let phone = model.phoneLook
        let device = UIDevice.current.model
        if phone.customized {
            if phone.terminalsKeptDark {
                return "Claude Code picks its colors on your computer, where terminals are dark: here they stay dark too."
            }
            return "Only on this \(device). Turned off, it dresses like your computer again."
        }
        guard let connection = model.selectedConnection, let look = connection.look else {
            return "Your computer sends its look when it connects; until then, Aurora."
        }
        let theme = look.current?.name ?? LookTheme.aurora.name
        return "Like Atelier on \(connection.computer.name): \(theme), \(look.terminal.font) \(look.terminal.size) pt."
    }
}

/// The themes to wear on this phone, dark ones first, each drawn in its own colors.
private struct ThemePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let computer = model.selectedConnection?.look
        let themes = model.phoneLook.themes(computer: computer)
        List {
            ForEach([ThemeAppearance.dark, .light], id: \.self) { appearance in
                let group = themes.filter { $0.appearance == appearance }
                if !group.isEmpty {
                    Section {
                        ForEach(group) { theme in
                            Button {
                                model.changePhoneLook { phone, computer in
                                    phone.choose(theme: theme, among: themes, computer: computer)
                                }
                            } label: {
                                ThemeRow(theme: theme, selected: model.phoneLook.theme?.id == theme.id)
                            }
                            .accessibilityIdentifier("theme-\(theme.id)")
                            .listRowBackground(Aurora.bg2)
                        }
                    } header: {
                        Text(appearance == .dark ? "Dark" : "Light").sectionLabelStyle()
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Aurora.bg1.ignoresSafeArea())
        .font(AuroraFont.ui(16, relativeTo: .body))
        .navigationTitle("Theme")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A theme's name beside a small card in its colors: its background, its text, and its brand fill.
private struct ThemeRow: View {
    let theme: LookTheme
    let selected: Bool

    var body: some View {
        let p = ThemePalette(theme: theme)
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: Aurora.radiusSmall, style: .continuous)
                .fill(Color(p.bg1))
                .overlay(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(Color(p.text)).frame(width: 22, height: 3)
                        Capsule().fill(Color(p.text3)).frame(width: 14, height: 3)
                        Capsule().fill(Color(p.brand)).frame(width: 15, height: 6)
                    }
                    .padding(.leading, 7)
                }
                .overlay(RoundedRectangle(cornerRadius: Aurora.radiusSmall, style: .continuous)
                    .strokeBorder(Color(p.lineStrong), lineWidth: 1))
                .frame(width: 46, height: 32)
            Text(theme.name)
                .foregroundStyle(Aurora.text)
            Spacer()
            if selected {
                Image(systemName: "checkmark").foregroundStyle(Aurora.violetLight)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
