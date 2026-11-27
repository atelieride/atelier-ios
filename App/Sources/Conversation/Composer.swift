import AtelierCore
import SwiftUI

/// The bottom of a Claude session's conversation: a field that grows with the text, Send, and Stop while Claude works.
/// An option of the card that takes text (a field, or feedback with Tab to amend) arms it: a chip names the option, the
/// placeholder says what to write, and Send answers that option with the text.
struct Composer: View {
    @Binding var text: String
    let placeholder: String
    /// The option the text answers, armed from the card; nil: Send types a prompt.
    let field: SessionDialog.Field?
    /// Claude works: Stop shows.
    let working: Bool
    /// The computer is online and still lists the session.
    let enabled: Bool
    /// Why the text can't go, or why the last Send or Stop didn't.
    let problem: String?
    let send: () -> Void
    let stop: () -> Void
    let cancelField: () -> Void
    @FocusState private var focused: Bool
    /// The field's least height and the round buttons' size, growing with the text size.
    @ScaledMetric(relativeTo: .body) private var control: CGFloat = 42
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let message = "Message Claude"

    var body: some View {
        let answering = field != nil
        let buttons = Self.buttons(working: working, hasText: !Self.words(text, answering: answering).isEmpty)
        let canSend = Self.canSend(text, answering: answering, enabled: enabled)
        VStack(alignment: .leading, spacing: 8) {
            if let problem {
                problemLine(problem)
                    .transition(.opacity)
            }
            if let field {
                chip(field)
                    .transition(.opacity)
            }
            HStack(alignment: .bottom, spacing: 8) {
                textField(answering: answering)
                if buttons.stop {
                    stopButton
                        .transition(.opacity)
                }
                if buttons.send {
                    sendButton(canSend)
                        .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The bar runs down to the screen's edge, under the home indicator.
        .background(Aurora.bg1.ignoresSafeArea(.container, edges: .bottom))
        .overlay(alignment: .top) {
            Rectangle().fill(Aurora.lineSoft).frame(height: 1)
        }
        .animation(reduceMotion ? nil : Aurora.fast, value: buttons)
        .animation(reduceMotion ? nil : Aurora.fast, value: field)
        .animation(reduceMotion ? nil : Aurora.fast, value: problem)
        // An option armed from the card puts the cursor here, also when the composer comes back for it in the card's
        // place.
        .onChange(of: field) { _, armed in
            if armed != nil { focused = true }
        }
        .onAppear {
            if field != nil { focused = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer")
    }

    private func textField(answering: Bool) -> some View {
        TextField(Self.message, text: $text, prompt: Text(placeholder).foregroundStyle(Aurora.text3), axis: .vertical)
            .font(AuroraFont.ui(15.5, relativeTo: .body))
            .foregroundStyle(Aurora.text)
            .tint(Aurora.violetLight)
            // An answer is one line on the computer.
            .lineLimit(answering ? 1...1 : 1...6)
            .focused($focused)
            .disabled(!enabled)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: control, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: control / 2, style: .continuous).fill(Aurora.bg2)
            }
            .overlay {
                RoundedRectangle(cornerRadius: control / 2, style: .continuous)
                    .strokeBorder(focused ? Aurora.lineStrong : Aurora.line, lineWidth: 1)
            }
            .overlay {
                // A tap anywhere on the capsule, its padding too, puts the cursor in; once there, the text takes
                // taps itself (where the cursor goes).
                if enabled, !focused {
                    Color.clear
                        .contentShape(RoundedRectangle(cornerRadius: control / 2, style: .continuous))
                        .onTapGesture { focused = true }
                }
            }
            .accessibilityIdentifier("composer-field")
    }

    private func sendButton(_ canSend: Bool) -> some View {
        Button {
            // The conversation comes back into view, the keyboard out of its way.
            focused = false
            send()
        } label: {
            Image(systemName: "arrow.up")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Aurora.onBrand)
                .frame(width: control, height: control)
                .background(Circle().fill(Aurora.brand))
                .contentShape(Circle())
        }
        .buttonStyle(RoundButtonStyle())
        .disabled(!canSend)
        .accessibilityLabel("Send")
        .accessibilityIdentifier("composer-send")
    }

    private var stopButton: some View {
        Button(action: stop) {
            Image(systemName: "stop.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Aurora.text)
                .frame(width: control, height: control)
                .background(Circle().fill(Aurora.bg3))
                .overlay(Circle().strokeBorder(Aurora.lineStrong, lineWidth: 1))
                .overlay {
                    // Offline, the state is the last one heard: nothing goes round.
                    if enabled { WorkingRing() }
                }
                .contentShape(Circle())
        }
        .buttonStyle(RoundButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel("Stop Claude")
        .accessibilityIdentifier("composer-stop")
    }

    private func problemLine(_ problem: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(AuroraFont.ui(12, .semibold, relativeTo: .footnote))
                .foregroundStyle(Aurora.error)
            Text(problem)
                .font(AuroraFont.ui(13, relativeTo: .footnote))
                .foregroundStyle(Aurora.textError)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(problem)
        .accessibilityIdentifier("composer-problem")
    }

    /// The option the text answers, and × to write a prompt instead.
    private func chip(_ field: SessionDialog.Field) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: "\(field.option.n). \(field.option.label)")
                .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                .foregroundStyle(Aurora.violetLight)
                .lineLimit(1)
            Button(action: cancelField) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Aurora.violetLight)
                    .frame(width: 24, height: 24)
                    // A finger's worth to tap, more than the cross shows.
                    .contentShape(Rectangle().inset(by: -10))
            }
            .buttonStyle(RoundButtonStyle())
            .accessibilityLabel(Self.cancelLabel(field))
            .accessibilityIdentifier("composer-cancel-field")
        }
        .padding(.leading, 10)
        .padding(.trailing, 2)
        .padding(.vertical, 2)
        .background(Capsule().fill(Aurora.violet.opacity(0.14)))
        .overlay(Capsule().strokeBorder(Aurora.violet.opacity(0.34), lineWidth: 1))
    }
}

/// Around Stop while Claude works: an arc in the working colour goes round the button's rim, its tail fading, so the
/// composer says Claude is at it even when the conversation's working line is out of view. It sits inside the
/// button's frame and only rotates: nothing around it moves. Reduce Motion keeps the whole ring still instead.
private struct WorkingRing: View {
    @State private var turned = false
    @Environment(\.motionReduced) private var reduced

    private static let line: CGFloat = 2
    /// The arc's ends on the circle, as fractions of a turn; the gradient spans exactly them, so the faded tail's
    /// round cap (before the start angle) takes the transparent end, not the bright one.
    private static let tail = 0.05
    private static let head = 0.38

    var body: some View {
        if reduced {
            Circle()
                .strokeBorder(Aurora.working.opacity(0.85), lineWidth: Self.line)
                .accessibilityHidden(true)
        } else {
            Circle()
                .inset(by: Self.line / 2)
                .trim(from: Self.tail, to: Self.head)
                .stroke(AngularGradient(colors: [Aurora.working.opacity(0), Aurora.working], center: .center,
                                        startAngle: .degrees(Self.tail * 360), endAngle: .degrees(Self.head * 360)),
                        style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                // Only the rotation repeats: the button's own transitions and layout keep their animations.
                .animation(.linear(duration: Motion.seconds(1100)).repeatForever(autoreverses: false)) { arc in
                    arc.rotationEffect(.degrees(turned ? 360 : 0))
                }
                .onAppear { turned = true }
                .accessibilityHidden(true)
        }
    }
}

/// Pressed, it darkens; nothing shrinks or shifts.
private struct RoundButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.08 : 0)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

// MARK: What the composer decides

extension Composer {
    /// Which round buttons show: Stop while Claude works, Send beside it once there is something to send.
    struct Buttons: Equatable {
        var stop: Bool
        var send: Bool
    }

    /// What a send that didn't go leaves in the composer.
    enum Outcome: Equatable {
        /// The text comes back into the field, with what to say about it, if anything.
        case giveBack(problem: String?)
        /// The text waits unsent in Claude's prompt on the computer: nothing comes back, and a notice says where it is.
        case leftOnComputer
    }

    /// Why a send or Stop didn't go, shown while the field still holds the text it was about.
    struct Refusal: Equatable {
        let message: String
        let text: String
    }

    static let requestChanged = "The request changed. Look at it again before answering."
    static let mayHaveReached = "It may have reached Claude. Look at the conversation before sending it again."

    /// The chip's ×, spoken: what the text would have answered.
    static func cancelLabel(_ field: SessionDialog.Field) -> String {
        "Cancel \(field.placeholder)"
    }

    static func buttons(working: Bool, hasText: Bool) -> Buttons {
        Buttons(stop: working, send: !working || hasText)
    }

    /// The text as the computer would take it: a prompt keeps its lines, an answer is one line.
    static func words(_ text: String, answering: Bool) -> String {
        answering ? DeviceMessage.fieldText(text) : DeviceMessage.sayText(text)
    }

    static func isTooLong(_ text: String, answering: Bool) -> Bool {
        words(text, answering: answering).utf8.count
            > (answering ? DeviceMessage.fieldLimitBytes : DeviceMessage.sayLimitBytes)
    }

    static func tooLong(answering: Bool) -> String {
        "Too long to send from here (\(answering ? 4 : 16) KB at most)."
    }

    static func canSend(_ text: String, answering: Bool, enabled: Bool) -> Bool {
        enabled && !words(text, answering: answering).isEmpty && !isTooLong(text, answering: answering)
    }

    /// The text past the limit says so; else a refusal, while the field holds what it gave back.
    static func problem(text: String, answering: Bool, refusal: Refusal?) -> String? {
        if isTooLong(text, answering: answering) { return tooLong(answering: answering) }
        guard let refusal, refusal.text == text else { return nil }
        return refusal.message
    }

    /// `computer`: its name. `listed`: the computer still lists the session.
    static func placeholder(computer: String, online: Bool, listed: Bool, field: SessionDialog.Field?) -> String {
        if !listed { return "This session ended" }
        if !online { return "Waiting for \(computer)…" }
        return field?.placeholder ?? message
    }

    /// `answering`: the text went to an option of the card, which says itself why the computer refused it.
    /// `cardSays`: the card shows a problem now, which this would only repeat.
    static func outcome(_ error: any Error, answering: Bool, cardSays: Bool = false) -> Outcome {
        if answering, cardSays { return .giveBack(problem: nil) }
        switch error {
        case SayError.leftInClaudesPrompt:
            return .leftOnComputer
        case SayError.empty:
            return .giveBack(problem: nil)
        case SayError.tooLong:
            return .giveBack(problem: tooLong(answering: answering))
        case SayError.refused(let message):
            return .giveBack(problem: message)
        case SessionDialog.SendError.notArmed:
            // The card changed before the text went: nothing took it.
            return .giveBack(problem: requestChanged)
        case SessionDialog.SendError.answering:
            // The card shows its answer on the way.
            return .giveBack(problem: nil)
        case RequestError.timedOut where !answering, RequestError.connectionLost where !answering:
            // The prompt went, and its answer didn't come: the computer may have typed it, and a second Send would
            // type it again.
            return .giveBack(problem: mayHaveReached)
        case RequestError.notConnected, RequestError.connectionLost:
            // Before or across the computer's answer: the card has nothing to say about it.
            return .giveBack(problem: SessionsView.answerError(error))
        case is RequestError where answering:
            return .giveBack(problem: nil)
        default:
            return .giveBack(problem: SessionsView.answerError(error))
        }
    }
}

/// A prompt that found Claude asking something on its way: it waits unsent in Claude's prompt on the computer.
struct LeftOnComputerNotice: View {
    let openTerminal: () -> Void
    let dismiss: () -> Void

    static let message = "Claude asked something meanwhile, so your text waits unsent in Claude's prompt on the "
        + "computer."

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            NoticeGlyph()
            VStack(alignment: .leading, spacing: 6) {
                Text(Self.message)
                    .font(AuroraFont.ui(14, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open the terminal", action: openTerminal)
                    .buttonStyle(NoticeButtonStyle())
                    .accessibilityIdentifier("left-on-computer-open")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            NoticeDismiss(id: "left-on-computer-dismiss", action: dismiss)
        }
        .notice(id: "left-on-computer")
    }
}

/// A prompt sent from here that Claude finished without: its entry never came into the conversation (the text may
/// wait in Claude's prompt on the computer). It takes the "sent" bubble's place until dismissed.
struct MissingPromptNotice: View {
    let prompt: PendingPrompt
    let dismiss: () -> Void

    static let message = "This message didn't show up in the conversation."

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            NoticeGlyph()
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: prompt.text)
                    .font(AuroraFont.ui(14, .medium, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(2)
                Text(Self.message)
                    .font(AuroraFont.ui(14, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            NoticeDismiss(id: "missing-prompt-dismiss", action: dismiss)
        }
        .notice(id: "missing-prompt")
    }
}

/// A notice's mark, in the waiting colour.
private struct NoticeGlyph: View {
    var body: some View {
        Image(systemName: "text.bubble")
            .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
            .foregroundStyle(Aurora.waiting)
            .accessibilityHidden(true)
    }
}

/// A notice's ×, a finger's worth to tap.
private struct NoticeDismiss: View {
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Aurora.text3)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle().inset(by: -10))
        }
        .buttonStyle(NoticeButtonStyle())
        .accessibilityLabel("Dismiss")
        .accessibilityIdentifier(id)
    }
}

private extension View {
    /// A notice above the bottom area: a floating card with a rim in the waiting colour.
    func notice(id: String) -> some View {
        padding(12)
            .background {
                RoundedRectangle(cornerRadius: Aurora.radiusCard, style: .continuous).fill(Aurora.bgFloat)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Aurora.radiusCard, style: .continuous)
                    .strokeBorder(Aurora.waiting.opacity(0.5), lineWidth: 1)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(id)
    }
}

/// The notice's actions: amber words, dimmed while pressed.
private struct NoticeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AuroraFont.ui(14, .semibold, relativeTo: .subheadline))
            .foregroundStyle(Aurora.waiting)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}
