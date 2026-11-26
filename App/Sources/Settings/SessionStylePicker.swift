import SwiftUI
import UIKit

/// Settings › Claude sessions: how a Claude session opens on this phone, as a conversation or in Terminal style, each
/// choice a small picture of itself. Screens already open take the new style at once (they read the same setting).
struct SessionStylePicker: View {
    @AppStorage private var style: ConversationStyle

    /// `defaults`: the model's, where the conversation screen reads the style too.
    init(defaults: UserDefaults) {
        _style = AppStorage(wrappedValue: .conversation, ConversationStyle.key, store: defaults)
    }

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                choice(.conversation, title: "Conversation") { ConversationPreview() }
                choice(.terminal, title: "Terminal style") { TerminalPreview() }
            }
            // One group to VoiceOver, named for what it chooses.
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Open Claude sessions as")
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            Text("Claude sessions").sectionLabelStyle()
        } footer: {
            // The ··· set apart, so its dots don't run into a dash at this size; VoiceOver names the button as it reads.
            (Text("How a Claude session opens on this \(UIDevice.current.model). Both scroll like a list and leave your computer as it is. The live terminal is always in ")
                + Text(verbatim: "···").tracking(2)
                + Text(" › Open Terminal."))
                .accessibilityLabel("How a Claude session opens on this \(UIDevice.current.model). Both scroll like a list and leave your computer as it is. The live terminal is always in More, Open Terminal.")
        }
    }

    /// A style as a card: its picture over a label with a radio mark. The chosen card is ringed in violet.
    private func choice(_ value: ConversationStyle, title: String,
                        @ViewBuilder preview: () -> some View) -> some View {
        let chosen = style == value
        let shape = RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
        return Button {
            style = value
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                PreviewBox { preview() }
                HStack(spacing: 7) {
                    RadioMark(on: chosen)
                    Text(title)
                        .font(AuroraFont.ui(15, .semibold))
                        .foregroundStyle(Aurora.text)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Aurora.bg2))
            // The chosen card: a violet border with a ring inside it, two points in all (inside the card, so the
            // list row never clips it); the other a hairline.
            .overlay(shape.strokeBorder(chosen ? Aurora.violet : Aurora.line, lineWidth: chosen ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(ChoiceButtonStyle())
        .animation(Aurora.fast, value: chosen)
        .accessibilityLabel(title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("style-\(value.rawValue)")
    }
}

/// A choice card pressed: a touch darker, nothing moves.
private struct ChoiceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

/// The chosen card's mark: a violet disc with a check; the other's, a quiet ring.
private struct RadioMark: View {
    let on: Bool

    var body: some View {
        ZStack {
            if on {
                Circle().fill(Aurora.violet).frame(width: 16, height: 16)
                Check()
                    .stroke(Aurora.onBrand, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    .frame(width: 18, height: 18)
            } else {
                Circle().strokeBorder(Aurora.text4, lineWidth: 1.5).frame(width: 14.5, height: 14.5)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }

    /// A check drawn on a 20-point grid, scaled to the mark.
    private struct Check: Shape {
        func path(in rect: CGRect) -> Path {
            let scale = rect.width / 20
            var path = Path()
            path.move(to: CGPoint(x: 6.5 * scale, y: 10.2 * scale))
            path.addLine(to: CGPoint(x: 8.8 * scale, y: 12.5 * scale))
            path.addLine(to: CGPoint(x: 13.5 * scale, y: 7.7 * scale))
            return path
        }
    }
}

/// A picture of a style: 118 pt on `bg0` with a soft hairline, its rows sitting at the bottom as the list does.
private struct PreviewBox<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        content
            .padding(9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .frame(height: 118)
            .background(shape.fill(Aurora.bg0))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Aurora.lineSoft, lineWidth: 1))
    }
}

/// The Conversation style in miniature: a prompt's bubble, lines of a reply, a tool row with its dot, more reply and
/// the composer.
private struct ConversationPreview: View {
    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    bubble.fill(Aurora.bg2)
                    bubble.fill(Aurora.violet.opacity(0.26))
                }
                .frame(width: width * 0.62, height: 16)
                .frame(maxWidth: .infinity, alignment: .trailing)
                line(width * 0.92)
                line(width * 0.7)
                HStack(spacing: 4) {
                    Circle().fill(Aurora.done).frame(width: 4, height: 4)
                    Capsule().fill(Aurora.lineStrong).frame(height: 4)
                }
                .padding(.horizontal, 5)
                .frame(height: 15)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Aurora.bg1))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Aurora.lineSoft, lineWidth: 1))
                line(width * 0.84)
                Capsule()
                    .fill(Aurora.bg2)
                    .overlay(Capsule().strokeBorder(Aurora.line, lineWidth: 1))
                    .frame(height: 16)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private var bubble: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8, bottomTrailingRadius: 3,
                               topTrailingRadius: 8, style: .continuous)
    }

    private func line(_ width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(Aurora.lineStrong)
            .frame(width: width, height: 5)
    }
}

/// The Terminal style in miniature: the same session in Claude Code's own lines, at a fixed tiny size.
private struct TerminalPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "> Find out why and fix it.")
                .foregroundStyle(Aurora.text)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Aurora.bg2))
            mark(Aurora.text) + Text(verbatim: " I'll start with the token.")
            mark(Aurora.done) + bold("Read") + Text(verbatim: "(src/auth/session.ts)")
            Text(verbatim: "\(TerminalText.resultMark) Read 184 lines")
                .padding(.leading, 9)
            mark(Aurora.error) + bold("Bash") + Text(verbatim: "(npm test -- auth)")
            Text(verbatim: "\(TerminalText.resultMark) 1 failed, 41 passed")
                .foregroundStyle(Aurora.textError)
                .padding(.leading, 9)
            Text(verbatim: ">")
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Aurora.lineStrong,
                                                                                           lineWidth: 1))
                .padding(.top, 3)
        }
        // A picture, not text to read: its size stays put whatever the text size.
        .font(.custom(AuroraFont.monoName(.regular), fixedSize: 8.5))
        .foregroundStyle(Aurora.text3)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func mark(_ tint: Color) -> Text {
        Text(verbatim: TerminalText.callMark).foregroundStyle(tint)
    }

    private func bold(_ name: String) -> Text {
        Text(verbatim: " \(name)").font(.custom(AuroraFont.monoName(.bold), fixedSize: 8.5)).foregroundStyle(Aurora.text)
    }
}
