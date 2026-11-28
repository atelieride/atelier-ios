import AtelierCore
import SwiftUI

/// An Allow or Deny tapped outside the app (a widget's `atelier://answer` link), to confirm before it goes.
struct AnswerRequest: Identifiable, Hashable {
    let computer: UUID
    let session: String
    /// The request the widget showed (`Session.wait`): the answer goes only while the session still waits for it.
    let wait: String
    let choice: PermissionChoice

    var id: String { "\(computer.uuidString)/\(session)/\(wait)/\(choice.rawValue)" }

    /// The session, while it still waits for this very request; nil once it was answered, replaced or ended.
    @MainActor
    func current(in connection: ComputerConnection) -> Session? {
        connection.sessions.first { $0.id == session && $0.answerableWait == wait }
    }

    /// What the Face ID prompt says: "Allow Bash npm test for Refactor the sidebar?".
    static func reason(_ choice: PermissionChoice, for session: Session) -> String {
        guard let permission = session.permission, !permission.isEmpty else {
            return "Answer \(session.title)'s request?"
        }
        return "\(choice == .allow ? "Allow" : "Deny") \(permission) for \(session.title)?"
    }
}

/// What the answer sheet does apart from drawing: its own ask as it appears, a tap's ask and send, and what it says
/// once the request changed. The sheet keeps one for as long as it shows.
@MainActor
@Observable
final class AnswerFlow {
    enum Phase: Equatable {
        /// Waiting for a tap: the sheet's own ask was cancelled.
        case ready
        case asking
        case sending(PermissionChoice)
        /// Face ID failed, or the computer refused or couldn't be reached: another tap tries again.
        case failed(String)
        /// The session no longer waits for that request: nothing is asked or sent.
        case changed
    }

    let request: AnswerRequest
    let connection: ComputerConnection
    private(set) var phase: Phase
    /// The session as last listed: the sheet still says whose request it was once the session ended.
    private(set) var seen: Session?
    /// The ask and send under way, one at a time: dropped with the sheet.
    @ObservationIgnored private var work: Task<Void, Never>?

    init(request: AnswerRequest, connection: ComputerConnection) {
        self.request = request
        self.connection = connection
        phase = request.current(in: connection) == nil ? .changed : .ready
        seen = connection.sessions.first { $0.id == request.session }
    }

    var listed: Session? { connection.sessions.first { $0.id == request.session } }

    var isBusy: Bool {
        switch phase {
        case .asking, .sending: true
        default: false
        }
    }

    /// The sheet has appeared: it asks by itself. False when the app is locked: the lock is drawn beneath sheets,
    /// so the sheet would show the session and its command over it; nothing is asked, and the sheet closes at once.
    func appear(lock: AppLock, router: Router) -> Bool {
        guard !lock.isLocked else { return false }
        start(request.choice, automatic: true, lock: lock, router: router)
        return true
    }

    /// A tap on Allow or Deny: asks for Face ID, then sends. Ignored while an ask or a send is under way: one
    /// confirmation, one answer.
    func tap(_ choice: PermissionChoice, lock: AppLock, router: Router) {
        start(choice, automatic: false, lock: lock, router: router)
    }

    /// The sheet goes: what is under way is dropped, unsent.
    func leave() {
        work?.cancel()
        work = nil
    }

    /// The computer listed the session anew.
    func listedChanged() {
        if let listed { seen = listed }
        // Answered or replaced on the Mac while the sheet waits for a tap: it says so at once.
        guard request.current(in: connection) == nil else { return }
        switch phase {
        case .ready, .failed: phase = .changed
        default: break
        }
    }

    /// Starts an ask, then the send, unless one is under way. The sheet is busy at once, before the task runs: a
    /// second tap finds it so, and can't start another ask.
    private func start(_ choice: PermissionChoice, automatic: Bool, lock: AppLock, router: Router) {
        guard work == nil else { return }
        switch phase {
        case .ready, .failed: break
        default: return
        }
        guard let session = request.current(in: connection) else {
            phase = .changed
            return
        }
        phase = .asking
        work = Task {
            await answer(choice, for: session, automatic: automatic, lock: lock, router: router)
            work = nil
        }
    }

    /// Asks for Face ID, then sends: each step only while the session still waits for that very request.
    private func answer(_ choice: PermissionChoice, for session: Session, automatic: Bool, lock: AppLock,
                        router: Router) async {
        let outcome = await lock.confirm(AnswerRequest.reason(choice, for: session), automatic: automatic)
        // The sheet went meanwhile (a newer link took over): nothing is sent.
        guard !Task.isCancelled else {
            phase = .ready
            return
        }
        if case .failure(let message) = outcome {
            // Cancelled: back to waiting for a tap. Failed: the sheet says why.
            phase = message.map(Phase.failed) ?? .ready
            return
        }
        // The prompt may have stayed up a while: what it confirmed must still be what is pending.
        guard let current = request.current(in: connection) else {
            phase = .changed
            return
        }
        phase = .sending(choice)
        do {
            try await connection.answer(current, choice)
            router.announce(Toast(symbol: choice == .allow ? "checkmark.circle.fill" : "hand.raised.fill",
                                  tint: choice == .allow ? Aurora.done : Aurora.text3,
                                  text: choice == .allow ? "Allowed · \(current.title)" : "Denied · \(current.title)"))
            // Only this sheet: a newer link's may be on screen by now.
            if case .answer(let shown)? = router.sheet, shown == request { router.sheet = nil }
        } catch RequestError.host(.busy, let message) where message == "The request changed" {
            phase = .changed
        } catch {
            phase = .failed(SessionsView.answerError(error))
        }
    }
}

/// The confirmation of an answer from outside the app: who asks, what, and Deny / Allow, the tapped one prominent
/// with the Face ID symbol. Every Allow or Deny made outside the app passes through Face ID: the sheet asks by itself
/// as it appears, and again on a tap. Nothing is asked or sent once the session no longer waits for that request
/// (answered on the Mac meanwhile): the sheet says so and offers the session instead. The lock and the app switcher's
/// cover are drawn beneath sheets, so the sheet closes, unsent, when the app goes to the background or locks, and as
/// it appears if the app is locked already.
struct AnswerSheet: View {
    /// Leaves the sheet for the session's terminal.
    let openSession: () -> Void
    @Environment(AppLock.self) private var lock
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var flow: AnswerFlow

    init(request: AnswerRequest, connection: ComputerConnection, openSession: @escaping () -> Void) {
        self.openSession = openSession
        _flow = State(initialValue: AnswerFlow(request: request, connection: connection))
    }

    private var request: AnswerRequest { flow.request }
    private var connection: ComputerConnection { flow.connection }
    private var phase: AnswerFlow.Phase { flow.phase }
    private var listed: Session? { flow.listed }
    private var seen: Session? { flow.seen }
    private var isBusy: Bool { flow.isBusy }

    var body: some View {
        NavigationStack {
            // Scrolls only when large text doesn't fit the sheet's height.
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let session = listed ?? seen {
                        header(session).sheetCascade(step: 0)
                    }
                    if phase == .changed {
                        changedCard
                            .transition(.opacity)
                    } else {
                        requestCard((listed ?? seen)?.permission).sheetCascade(step: 1)
                    }
                    if case .failed(let message) = phase {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(AuroraFont.ui(14, .medium, relativeTo: .footnote))
                            .foregroundStyle(Aurora.textError)
                            .fixedSize(horizontal: false, vertical: true)
                            // One element that reads the message (not the icon's "Warning").
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(message)
                            .accessibilityIdentifier("answer-error")
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .animation(Aurora.medium, value: phase)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) {
                actions
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            }
            .background(Aurora.bg1.ignoresSafeArea())
            .navigationTitle("Permission request")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isBusy)
                        .accessibilityIdentifier("answer-cancel")
                }
            }
            .toolbarBackground(Aurora.bg1, for: .navigationBar)
        }
        .sheetDepth(detents: [.height(340), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Aurora.bg1)
        .presentationCornerRadius(24)
        .interactiveDismissDisabled(isBusy)
        // Asks by itself as it appears; closes at once instead behind the lock.
        .task { if !flow.appear(lock: lock, router: router) { close() } }
        .onDisappear { flow.leave() }
        // Never on `.inactive`: the Face ID prompt itself makes the app inactive.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { close() }
        }
        .onChange(of: lock.isLocked) { _, locked in
            if locked { close() }
        }
        .onChange(of: listed) { _, _ in flow.listedChanged() }
    }

    // MARK: Parts

    /// The session's avatar, title, project and computer. Present in every phase: it names the sheet for UI tests.
    private func header(_ session: Session) -> some View {
        let project = connection.projects.first { $0.id == session.project }
        return HStack(spacing: 14) {
            SessionAvatar(title: session.title, color: Aurora.sessionColor(session.color), state: session.state,
                          ring: session.state == .waiting ? Aurora.waiting : nil, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.title)
                    .font(AuroraFont.ui(18, .semibold, relativeTo: .headline))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if let project {
                        Text(project.name)
                            .font(AuroraFont.ui(14, .medium, relativeTo: .subheadline))
                            .foregroundStyle(Aurora.projectName(project.color, else: Aurora.text2))
                        Text(verbatim: "·")
                            .foregroundStyle(Aurora.text4)
                            .accessibilityHidden(true)
                    }
                    Text(connection.computer.name)
                        .foregroundStyle(Aurora.text3)
                }
                .font(AuroraFont.ui(14, relativeTo: .subheadline))
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("answer-sheet")
    }

    /// What the session wants, in mono, on the amber of a wait.
    private func requestCard(_ permission: String?) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Aurora.waiting)
                Text("Wants to run")
                    .sectionLabelStyle()
            }
            Text(permission ?? "A permission")
                .font(AuroraFont.mono(15, .medium, relativeTo: .body))
                .foregroundStyle(Aurora.text)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(waitBackground)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wants to run \(permission ?? "a tool")")
        .accessibilityIdentifier("answer-request")
    }

    private var changedCard: some View {
        let name = connection.computer.name
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Aurora.waiting)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Aurora.waiting.opacity(0.12)))
                .overlay(Circle().strokeBorder(Aurora.waiting.opacity(0.3), lineWidth: 1))
            VStack(alignment: .leading, spacing: 4) {
                Text("The request changed")
                    .font(AuroraFont.ui(16.5, .semibold, relativeTo: .body))
                    .foregroundStyle(Aurora.text)
                Text(listed == nil
                     ? "The session has ended on \(name). Nothing was sent."
                     : "It was answered or replaced on \(name). Nothing was sent: open the session to see where it stands.")
                    .font(AuroraFont.ui(14.5, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(waitBackground)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("answer-changed")
    }

    private var waitBackground: some View {
        RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
            .fill(Aurora.waiting.opacity(0.06))
            .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bg0.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                .strokeBorder(Aurora.waiting.opacity(0.26), lineWidth: 1))
    }

    @ViewBuilder
    private var actions: some View {
        if phase == .changed {
            if listed != nil {
                Button("Open session", action: openSession)
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("answer-open-session")
            }
        } else {
            HStack(spacing: 10) {
                choiceButton(.deny)
                choiceButton(.allow)
            }
        }
    }

    /// The tapped choice is the prominent one, with the Face ID symbol; either asks for Face ID before it goes.
    @ViewBuilder
    private func choiceButton(_ choice: PermissionChoice) -> some View {
        let button = Button {
            flow.tap(choice, lock: lock, router: router)
        } label: {
            HStack(spacing: 8) {
                if phase == .sending(choice) {
                    BrandSpinner(size: 16, lineWidth: 2)
                } else if choice == request.choice {
                    Image(systemName: AppLock.methodSymbol)
                        .font(.system(size: 17, weight: .medium))
                }
                Text(phase == .sending(choice) ? (choice == .allow ? "Allowing…" : "Denying…")
                     : choice == .allow ? "Allow" : "Deny")
            }
        }
        .disabled(isBusy)
        .accessibilityHint("Asks for \(AppLock.methodName) first")
        .accessibilityIdentifier(choice == .allow ? "answer-allow" : "answer-deny")
        if choice == request.choice {
            button.buttonStyle(PrimaryButtonStyle())
        } else {
            button.buttonStyle(SecondaryButtonStyle())
        }
    }

    /// Leaves without sending, at once (the app switcher's snapshot is taken as the app goes): the widget can be
    /// tapped again.
    private func close() {
        flow.leave()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { dismiss() }
    }
}
