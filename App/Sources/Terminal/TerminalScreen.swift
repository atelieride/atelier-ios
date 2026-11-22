import AtelierCore
import SwiftUI

/// A session's terminal, full screen: SwiftTerm, the accessory keys, the session's state in the title, and "Fit to
/// iPhone" while an Atelier window owns the size.
struct TerminalScreen: View {
    let connection: ComputerConnection
    let sessionID: String
    @Environment(\.dismiss) private var dismiss
    @State private var stream: TerminalStream?
    @State private var controller = TerminalController()

    private var session: Session? { connection.sessions.first { $0.id == sessionID } }
    private var project: Project? { session.flatMap { s in connection.projects.first { $0.id == s.project } } }

    var body: some View {
        ZStack {
            Aurora.bg0.ignoresSafeArea()
            if let stream {
                TerminalHost(stream: stream, controller: controller)
                    .ignoresSafeArea(.container, edges: .bottom)
                overlays(stream)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { title }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    controller.toggleKeyboard()
                } label: {
                    Image(systemName: controller.keyboardShown ? "keyboard.chevron.compact.down" : "keyboard")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(controller.keyboardShown ? "Hide keyboard" : "Show keyboard")
                .accessibilityIdentifier("toggle-keyboard")
            }
        }
        .toolbarBackground(Aurora.bg1, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .onAppear {
            if stream == nil { stream = connection.openTerminal(sessionID) }
        }
        .onDisappear {
            if let stream { connection.closeTerminal(stream) }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: stream?.ownsSize)
    }

    private var title: some View {
        VStack(spacing: 1) {
            HStack(spacing: 7) {
                if let session { StateDot(state: session.state, size: 8) }
                Text(session?.title ?? "Terminal")
                    .font(AuroraFont.ui(16, .semibold, relativeTo: .headline))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
            }
            if let session {
                HStack(spacing: 5) {
                    if let project {
                        ProjectDot(color: project.color, size: 6)
                        Text(project.name)
                    }
                    Text("·")
                    Text(Aurora.label(session.state))
                        .foregroundStyle(Aurora.state(session.state))
                }
                .font(AuroraFont.ui(12, relativeTo: .caption))
                .foregroundStyle(Aurora.text4)
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("terminal-title")
    }

    @ViewBuilder
    private func overlays(_ stream: TerminalStream) -> some View {
        switch stream.phase {
        case .failed(let message):
            ZStack {
                Aurora.bg0.ignoresSafeArea()
                MessageView(symbol: "terminal", tint: Aurora.error, title: "This session isn't available",
                            message: message) {
                    Button("Back to sessions") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                }
            }
            .transition(.opacity)
        case .waiting, .attaching:
            if !controller.hasContent {
                VStack(spacing: 14) {
                    BrandSpinner(size: 28, lineWidth: 3)
                    Text(connection.status == .online ? "Opening the terminal…" : "Waiting for \(connection.computer.name)…")
                        .font(AuroraFont.ui(15, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.text3)
                }
                .transition(.opacity)
            } else if connection.status != .online {
                VStack {
                    ConnectionPill(connection: connection)
                        .padding(.top, 10)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        case .ended:
            VStack {
                Spacer()
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Aurora.text3)
                    Text("This session ended")
                        .font(AuroraFont.ui(15, .medium, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.text2)
                    Spacer()
                    Button("Back") { dismiss() }
                        .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.violetLight)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bgFloat))
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .strokeBorder(Aurora.lineStrong, lineWidth: 1))
                .padding(16)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        case .live:
            if !stream.ownsSize {
                FitBar(size: stream.hostSize) {
                    withAnimation(Aurora.slow) { stream.takeSize() }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}

/// Shown while another view owns the terminal's size.
private struct FitBar: View {
    let size: TerminalSize?
    let fit: () -> Void

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 12) {
                Image(systemName: "macwindow")
                    .foregroundStyle(Aurora.violetLight)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Sized for the computer")
                        .font(AuroraFont.ui(14, .medium, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text2)
                    if let size {
                        Text("\(size.cols) × \(size.rows)")
                            .font(AuroraFont.mono(12, relativeTo: .caption))
                            .foregroundStyle(Aurora.text4)
                    }
                }
                Spacer(minLength: 8)
                Button(action: fit) {
                    Text("Fit to \(UIDevice.current.model)")
                        .font(AuroraFont.ui(14, .semibold, relativeTo: .footnote))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Aurora.brand))
                        .shadow(color: Aurora.pink.opacity(0.4), radius: 8, y: 3)
                }
                .accessibilityIdentifier("fit-to-device")
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bgFloat))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                .strokeBorder(Aurora.violetSoft.opacity(0.3), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }
}
