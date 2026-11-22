import AtelierCore
import SwiftUI

/// Typing the 12-symbol code: three groups of four boxes over one hidden field, so typing, deleting, the keyboard's
/// paste and the Paste button all go through the same normalisation (protocol §2).
struct EnterCodeView: View {
    @Binding var path: [Router.PairingRoute]
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var rejected: Character?
    @State private var shake = 0
    @State private var relay = ""
    @State private var focused = false

    private var entry: PairingCode.Entry { PairingCode.entry(text) }

    private var relayCheck: Result<RelayEndpoint, RelayEndpoint.Rejection> {
        do { return .success(try RelayEndpoint(validating: relay, policy: model.environment.relayPolicy)) }
        catch { return .failure(error) }
    }

    private var canPair: Bool {
        if entry.code == nil { return false }
        if case .failure = relayCheck { return false }
        return true
    }

    var body: some View {
        ZStack {
            AuroraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Enter the code")
                        .font(AuroraFont.ui(30, .semibold, relativeTo: .largeTitle))
                        .foregroundStyle(Aurora.text)
                    Text("It's in Atelier's pairing sheet on your computer.")
                        .font(AuroraFont.ui(17, relativeTo: .body))
                        .foregroundStyle(Aurora.text3)
                        .padding(.top, 6)

                    CodeBoxes(symbols: entry.symbols, focused: focused)
                        .padding(.top, 30)
                        .modifier(Shake(trigger: shake))
                        .animation(.linear(duration: 0.35), value: shake)
                        .contentShape(Rectangle())
                        .onTapGesture { focused = true }
                        .overlay {
                            // The field that really takes the input, invisible over the boxes.
                            CodeTextField(symbols: $text, focused: focused, onRejected: reject, onSubmit: pair)
                        }

                    HStack(spacing: 10) {
                        Group {
                            if let rejected {
                                Label("“\(String(rejected))” isn't used in Atelier codes", systemImage: "exclamationmark.circle")
                                    .foregroundStyle(Aurora.textError)
                            } else {
                                Text("\(entry.symbols.count) of 12")
                                    .foregroundStyle(Aurora.text4)
                                    .monospacedDigit()
                            }
                        }
                        .font(AuroraFont.ui(14, relativeTo: .footnote))
                        .transition(.opacity)
                        Spacer()
                        PasteButton(payloadType: String.self) { strings in
                            guard let pasted = strings.first else { return }
                            Task { @MainActor in paste(pasted) }
                        }
                        .buttonBorderShape(.capsule)
                        .labelStyle(.titleAndIcon)
                        .tint(Aurora.bg3)
                    }
                    .padding(.top, 14)
                    .animation(Aurora.fast, value: rejected)

                    if model.environment.relayPolicy.allowsLocalHTTP {
                        relayField.padding(.top, 28)
                    }

                    Button(action: pair) {
                        Label("Pair", systemImage: "link")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canPair)
                    .padding(.top, 32)
                    .accessibilityIdentifier("code-pair")
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.never)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear {
            relay = model.relayForCodes
            focused = true
        }
        .sensoryFeedback(.error, trigger: shake)
    }

    /// Debug builds: which relay a typed code goes to (a relay on the Mac, for development).
    private var relayField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Relay").sectionLabelStyle()
                Text("DEBUG")
                    .font(AuroraFont.mono(10, .bold, relativeTo: .caption2))
                    .foregroundStyle(Aurora.waiting)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Aurora.waiting.opacity(0.12)))
            }
            TextField("http://localhost:8787", text: $relay)
                .font(AuroraFont.mono(15, relativeTo: .body))
                .foregroundStyle(Aurora.text)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous).fill(Aurora.bg2))
                .overlay(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
                    .strokeBorder(relayError == nil ? Aurora.line : Aurora.error.opacity(0.55), lineWidth: 1))
                .accessibilityIdentifier("relay-field")
            if let relayError {
                Text(relayError)
                    .font(AuroraFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Aurora.textError)
            }
        }
    }

    private var relayError: String? {
        guard case .failure(let rejection) = relayCheck else { return nil }
        return switch rejection {
        case .insecure: "http works only to this Mac, localhost or a private network address."
        case .unsupportedScheme: "Use an http:// or https:// address."
        case .malformed: "That isn't a valid address."
        }
    }

    private func reject(_ character: Character?) {
        rejected = character
        if character != nil { shake += 1 }
    }

    /// The Paste button: the same normalisation as typing.
    private func paste(_ pasted: String) {
        let entry = PairingCode.entry(pasted)
        reject(entry.rejected)
        text = entry.symbols
    }

    private func pair() {
        guard let code = entry.code, case .success(let endpoint) = relayCheck else { return }
        model.relayForCodes = endpoint.string
        focused = false
        model.beginPairing(PairingRequest(code: code, relay: endpoint))
        path.append(.pairing)
    }
}

/// Twelve boxes in three groups; the next empty one glows.
private struct CodeBoxes: View {
    let symbols: String
    let focused: Bool
    @State private var caretOn = true

    var body: some View {
        let chars = Array(symbols)
        HStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { group in
                HStack(spacing: 5) {
                    ForEach(0..<4, id: \.self) { slot in
                        let index = group * 4 + slot
                        box(index < chars.count ? String(chars[index]) : nil, isNext: focused && index == chars.count)
                    }
                }
                if group < 2 {
                    Capsule().fill(Aurora.text4).frame(width: 6, height: 2)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Code, \(symbols.count) of 12 characters")
        .accessibilityValue(symbols.map(String.init).joined(separator: " "))
    }

    private func box(_ symbol: String?, isNext: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: Aurora.radiusSmall + 2, style: .continuous)
                .fill(symbol == nil ? Aurora.bg2 : Aurora.bg3)
            RoundedRectangle(cornerRadius: Aurora.radiusSmall + 2, style: .continuous)
                .strokeBorder(isNext ? Aurora.violet : (symbol == nil ? Aurora.line : Aurora.lineStrong),
                              lineWidth: isNext ? 1.5 : 1)
                .shadow(color: isNext ? Aurora.violet.opacity(0.55) : .clear, radius: 6)
            if let symbol {
                Text(symbol)
                    .font(AuroraFont.mono(22, .medium, relativeTo: .title2))
                    .foregroundStyle(Aurora.text)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else if isNext {
                Capsule()
                    .fill(Aurora.violetLight)
                    .frame(width: 2, height: 20)
                    .opacity(caretOn ? 1 : 0)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 0.55).repeatForever()) { caretOn.toggle() }
                    }
            }
        }
        .frame(maxWidth: 30)
        .aspectRatio(0.74, contentMode: .fit)
        .animation(Aurora.fast, value: symbol)
    }
}

/// A short horizontal shake for refused input.
struct Shake: ViewModifier, Animatable {
    var trigger: Int
    var animatableData: CGFloat

    init(trigger: Int) {
        self.trigger = trigger
        animatableData = CGFloat(trigger)
    }

    func body(content: Content) -> some View {
        content.offset(x: sin(animatableData * .pi * 4) * 6)
    }
}
