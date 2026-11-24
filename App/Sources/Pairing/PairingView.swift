import AtelierCore
import SwiftUI

/// "Confirm on your computer": the pairing in progress, its outcome, and clear reasons when it fails.
struct PairingView: View {
    @Binding var path: [Router.PairingRoute]
    let isModal: Bool
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(Notifications.self) private var notifications

    var body: some View {
        ZStack {
            AuroraBackground()
            if let flow = model.pairing {
                Content(flow: flow, retry: { retry(flow) }, back: back, finish: finish)
            } else {
                BrandSpinner()
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    private func finish() {
        router.pairingFinished(model: model, firstComputer: model.computers.count == 1,
                               askNotifications: notifications.shouldAsk)
    }

    private func retry(_ flow: PairingFlow) {
        model.beginPairing(flow.request)
    }

    private func back() {
        model.endPairing()
        path.removeAll { $0 == .pairing }
    }

    private struct Content: View {
        let flow: PairingFlow
        let retry: () -> Void
        let back: () -> Void
        let finish: () -> Void

        var body: some View {
            VStack(spacing: 0) {
                Spacer()
                switch flow.phase {
                case .failed(let failure):
                    let text = failure.text
                    MessageView(symbol: failure.symbol, tint: failure.tint, title: text.title, message: text.message) {
                        Button("Try again", action: retry)
                            .buttonStyle(PrimaryButtonStyle())
                            .accessibilityIdentifier("pairing-retry")
                        Button("Back", action: back)
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("pairing-failed")
                case .paired(let computer):
                    PairedBadge(name: computer.name)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        .task {
                            try? await Task.sleep(for: .milliseconds(1100))
                            finish()
                        }
                default:
                    progress
                }
                Spacer()
                if !flow.phase.isOver {
                    Button("Cancel", action: back)
                        .buttonStyle(QuietButtonStyle())
                        .padding(.bottom, 16)
                        .accessibilityIdentifier("pairing-cancel")
                }
            }
            .padding(.horizontal, 24)
            .animation(Aurora.slow, value: flow.phase)
            .sensoryFeedback(trigger: flow.phase) { _, phase in
                switch phase {
                case .paired: .success
                case .failed: .error
                case .confirming: .impact(weight: .light)
                default: nil
                }
            }
        }

        private var progress: some View {
            VStack(spacing: 18) {
                PairingOrbit(confirming: flow.phase.isConfirming)
                    .padding(.bottom, 12)
                Text(title)
                    .font(AuroraFont.ui(26, .semibold, relativeTo: .title))
                    .foregroundStyle(Aurora.text)
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                    .accessibilityIdentifier("pairing-title")
                Text(message)
                    .font(AuroraFont.ui(17, relativeTo: .body))
                    .foregroundStyle(Aurora.text3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                if flow.phase.isConfirming {
                    Text(flow.request.code.formatted)
                        .font(AuroraFont.mono(17, .medium, relativeTo: .body))
                        .foregroundStyle(Aurora.text2)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(Aurora.bg3))
                        .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
                        .padding(.top, 6)
                        .accessibilityLabel("Code \(flow.request.code.formatted)")
                }
            }
            .frame(maxWidth: 420)
        }

        private var title: String {
            switch flow.phase {
            case .waitingForComputer: "Waiting for your computer"
            case .confirming: "Confirm on your computer"
            default: "Connecting…"
            }
        }

        private var message: String {
            switch flow.phase {
            case .waitingForComputer:
                "Keep Atelier open on it, with the pairing sheet showing."
            case .confirming(let name?):
                "On \(name), choose Allow to pair this \(UIDevice.current.model)."
            case .confirming:
                // A typed code: the computer is named only once it allows this device.
                "In Atelier, choose Allow to pair this \(UIDevice.current.model)."
            default:
                "Reaching \(flow.computerName ?? "your computer") through the relay."
            }
        }
    }
}

/// The phone and the computer, with a brand-gradient ring turning between them.
private struct PairingOrbit: View {
    let confirming: Bool
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .fill(Aurora.violet.opacity(confirming ? 0.16 : 0.08))
                .frame(width: 150, height: 150)
                .blur(radius: 20)
            Circle()
                .strokeBorder(Aurora.line, lineWidth: 1)
                .frame(width: 132, height: 132)
            Circle()
                .trim(from: 0, to: 0.32)
                .stroke(Aurora.brandHorizontal, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .frame(width: 132, height: 132)
                .rotationEffect(.degrees(spin ? 360 : 0))
            Image(systemName: confirming ? "laptopcomputer.and.iphone" : "iphone.radiowaves.left.and.right")
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(Aurora.text)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .contentTransition(.symbolEffect(.replace))
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { spin = true }
        }
        .accessibilityHidden(true)
    }
}

private struct PairedBadge: View {
    let name: String
    @State private var shown = false

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(Aurora.done.opacity(0.14)).frame(width: 110, height: 110)
                Circle().strokeBorder(Aurora.done.opacity(0.4), lineWidth: 1).frame(width: 110, height: 110)
                Image(systemName: "checkmark")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(Aurora.done)
                    .scaleEffect(shown ? 1 : 0.4)
                    .opacity(shown ? 1 : 0)
            }
            .shadow(color: Aurora.done.opacity(0.4), radius: 18)
            Text("Paired with \(name)")
                .font(AuroraFont.ui(26, .semibold, relativeTo: .title))
                .foregroundStyle(Aurora.text)
                .multilineTextAlignment(.center)
        }
        .onAppear { withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { shown = true } }
        .accessibilityIdentifier("pairing-done")
    }
}

extension PairingFlow.Phase {
    var isOver: Bool {
        switch self {
        case .paired, .failed, .cancelled: true
        default: false
        }
    }

    var isConfirming: Bool {
        if case .confirming = self { return true }
        return false
    }
}

extension PairingFlow.Failure {
    var text: (title: String, message: String) {
        switch self {
        case .declined: ("Pairing declined", "Someone chose Deny on the computer.")
        case .expired: ("The request expired", "Nobody chose Allow in time, or the code ran out. Get a fresh code and try again.")
        case .remoteAccessOff: ("Remote access is off", "Turn on “Allow access from iPhone” in Atelier's settings, then try again.")
        case .codeNotFound: ("Code expired or already used", "Each code works once, for five minutes. Check it, or get a fresh one from the pairing sheet.")
        case .tooManyAttempts: ("Too many attempts", "Wait a minute, then try again.")
        case .unreachable: ("Can't reach the relay", "Check your connection and try again.")
        case .identityMismatch: ("Not the computer in the QR code", "Its identity doesn't match the code. Scan the code again, from your computer's own screen.")
        case .timedOut: ("No answer from the computer", "Nobody confirmed in time. Try again and choose Allow on the computer.")
        case .interrupted: ("The computer went away", "It disconnected before deciding. Try again.")
        case .incompatible: ("Update needed", "This computer's Atelier speaks another version of the protocol. Update both apps.")
        }
    }

    var symbol: String {
        switch self {
        case .declined: "hand.raised.fill"
        case .expired, .timedOut: "clock.badge.exclamationmark"
        case .remoteAccessOff: "iphone.slash"
        case .codeNotFound: "questionmark.circle"
        case .tooManyAttempts: "hourglass"
        case .unreachable, .interrupted: "wifi.exclamationmark"
        case .identityMismatch: "exclamationmark.shield.fill"
        case .incompatible: "arrow.triangle.2.circlepath"
        }
    }

    var tint: Color {
        switch self {
        case .identityMismatch, .declined: Aurora.error
        case .expired, .timedOut, .tooManyAttempts: Aurora.waiting
        default: Aurora.violetSoft
        }
    }
}
