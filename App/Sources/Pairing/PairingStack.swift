import AtelierCore
import SwiftUI

/// Welcome → Scan QR / Enter code → Pairing. The app's root before the first pairing, a full-screen cover when
/// pairing another computer.
struct PairingStack: View {
    @Binding var path: [Router.PairingRoute]
    let isModal: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeView(isModal: isModal, onClose: { dismiss() })
                .navigationDestination(for: Router.PairingRoute.self) { route in
                    switch route {
                    case .scanner: ScannerScreen(path: $path)
                    case .enterCode: EnterCodeView(path: $path)
                    case .pairing: PairingView(path: $path, isModal: isModal)
                    }
                }
        }
        .tint(Aurora.violetLight)
    }
}

struct WelcomeView: View {
    let isModal: Bool
    var onClose: () -> Void
    @Environment(\.startDemo) private var startDemo
    @State private var appeared = false

    var body: some View {
        ZStack {
            AuroraBackground()
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: isModal ? 24 : 56)
                    BrandMark(size: 92)
                        .scaleEffect(appeared ? 1 : 0.92)
                        .opacity(appeared ? 1 : 0)
                        .launchMark(.welcome)
                    Text(isModal ? "Pair another computer" : "Atelier")
                        .font(AuroraFont.ui(isModal ? 28 : 38, .semibold, relativeTo: .largeTitle))
                        .foregroundStyle(Aurora.text)
                        .padding(.top, 22)
                        .launchRise(step: 1)
                    Text("Your Claude Code sessions, from your pocket.")
                        .font(AuroraFont.ui(17, relativeTo: .body))
                        .foregroundStyle(Aurora.text3)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
                        .launchRise(step: 2)

                    VStack(alignment: .leading, spacing: 14) {
                        Step(number: 1, text: "On your computer, open Atelier › Settings › iPhone and choose **Pair iPhone…**")
                        Step(number: 2, text: "Scan the QR code it shows, or type its 12-character code.")
                        Step(number: 3, text: "Choose **Allow** on the computer.")
                    }
                    .card()
                    .padding(.top, 34)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 8)
                    .launchRise(step: 3)

                    Spacer(minLength: 28)

                    VStack(spacing: 12) {
                        NavigationLink(value: Router.PairingRoute.scanner) {
                            Label("Scan QR code", systemImage: "qrcode.viewfinder")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("welcome-scan")
                        NavigationLink(value: Router.PairingRoute.enterCode) {
                            Label("Enter code", systemImage: "keyboard")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("welcome-enter-code")
                    }
                    .padding(.top, 8)
                    .launchRise(step: 4)

                    // For someone without Atelier yet (and App Review): the demo, and Atelier on the site. Not when
                    // pairing another computer: Atelier is already there.
                    if !isModal, let startDemo {
                        NewToAtelierCard(startDemo: startDemo)
                            .padding(.top, 28)
                            .launchRise(step: 5)
                    }

                    Label("End-to-end encrypted. The relay only forwards what it can't read.", systemImage: "lock.fill")
                        .font(AuroraFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text4)
                        .multilineTextAlignment(.center)
                        .padding(.top, 18)
                        .padding(.bottom, 12)
                        .launchRise(step: 6)
                }
                .padding(.horizontal, 22)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .toolbar {
            if isModal {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: onClose)
                }
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear { withAnimation(Aurora.slow.delay(0.05)) { appeared = true } }
    }

    private struct Step: View {
        let number: Int
        let text: LocalizedStringKey

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(number)")
                    .font(AuroraFont.mono(13, .bold, relativeTo: .footnote))
                    .foregroundStyle(Aurora.onBrand)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Aurora.brand))
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 7 }
                Text(text)
                    .font(AuroraFont.ui(16, relativeTo: .body))
                    .foregroundStyle(Aurora.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
