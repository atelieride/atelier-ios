import AppIntents
import AtelierCore
import SwiftUI
import WidgetKit

// Needs you: how many sessions wait for the person and the first in line (small); one request at a time, with Allow
// and Deny for a permission or Answer for a question, and an arrow to the next one (medium). "All clear" when nobody
// waits. Every tap but the arrow's is a link into the app: Allow and Deny open its Face ID confirmation of that very
// request. The Lock Screen's Needs you widgets are in AccessoryViews.swift.

/// What a waiting session asks, as the widgets show it.
enum WaitingRequest {
    /// A permission that still carries its wait: answered from the widget, through the app's confirmation.
    case permission(String, wait: String)
    /// A question: read here, answered in the session.
    case question(String?)
    /// Stopped with an error.
    case error(String?)
    /// Anything else, a request patched in from a notice among them (it carries no wait): the session only opens.
    case other(String?)

    init(_ item: WidgetSnapshot.Item) {
        if let wait = item.answerableWait {
            self = .permission(item.permission ?? "A permission", wait: wait)
        } else if item.state == .error {
            self = .error(item.detail)
        } else if item.waitingFor == .question {
            self = .question(item.detail)
        } else {
            self = .other(item.detail)
        }
    }

    /// The row's second line, after the project: what kind of request it is.
    var status: String {
        switch self {
        case .permission: "Needs permission"
        case .question: "Has a question"
        case .error: "Stopped"
        case .other: "Waiting for you"
        }
    }

    /// What the well says: the command, the question, the error, or the latest line, never the status again.
    var text: String {
        func told(_ detail: String?, else fallback: String) -> String {
            guard let detail, !detail.isEmpty, detail != status else { return fallback }
            return detail
        }
        return switch self {
        case .permission(let command, _): command
        case .question(let detail): told(detail, else: "Claude is waiting for your answer")
        case .error(let detail): told(detail, else: "Stopped with an error")
        case .other(let detail): told(detail, else: "Open it to see what it needs")
        }
    }

    var symbol: String {
        switch self {
        case .permission: "hand.raised"
        case .question: "bubble.left"
        case .error: "exclamationmark.triangle"
        case .other: "bell"
        }
    }

    var tint: Color {
        if case .error = self { Aurora.error } else { Aurora.waiting }
    }
}

/// "3 working · 1 ready": what the rest of the computer is doing when nobody waits.
func restLine(_ snapshot: WidgetSnapshot) -> String {
    var parts: [String] = []
    let working = snapshot.count(.working)
    let review = snapshot.count(.review)
    if working > 0 { parts.append("\(working) working") }
    if review > 0 { parts.append("\(review) ready") }
    return parts.isEmpty ? "Nothing running" : parts.joined(separator: " · ")
}

// MARK: Small

/// How many sessions wait and the first in line; a tap opens that session. "All clear" when nobody waits.
struct NeedsYouSmall: View {
    let entry: SnapshotEntry
    let family: WidgetFamily

    var body: some View {
        if let snapshot = entry.snapshot {
            if let first = snapshot.waiting.first {
                count(snapshot, first: first)
                    .widgetURL(AtelierLink.open(computer: snapshot.computer.id, session: first.id).url)
                    .widgetChrome(.waiting, family: family)
            } else {
                NeedsYouAllClear(snapshot: snapshot, date: entry.date, family: family)
            }
        } else {
            PairYourMac(widget: "Needs you", family: family)
        }
    }

    private func count(_ snapshot: WidgetSnapshot, first: WidgetSnapshot.Item) -> some View {
        let waiting = snapshot.count(.needs)
        let request = WaitingRequest(first)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                WidgetLabel("Needs you", color: Aurora.waiting)
                Spacer(minLength: 6)
                WidgetMark()
            }
            HStack(alignment: .bottom, spacing: 8) {
                Text("\(waiting)")
                    .font(AuroraFont.ui(54, .semibold, relativeTo: .largeTitle))
                    .tracking(-1.08)
                    .foregroundStyle(Aurora.waiting)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .widgetAccentable()
                Text(waiting == 1 ? "session\nwaiting" : "sessions\nwaiting")
                    .font(AuroraFont.ui(12, relativeTo: .caption))
                    .lineSpacing(0)
                    .foregroundStyle(Aurora.text2)
                    .fixedSize()
                    .padding(.bottom, 11)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(waiting == 1 ? "1 session waiting" : "\(waiting) sessions waiting")
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(first.title)
                    .font(AuroraFont.ui(12.5, .semibold, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                    .privacySensitive()
                if snapshot.isStale(at: entry.date) {
                    // Old data: how old matters more than the command.
                    UpdatedNote(snapshot: snapshot, date: entry.date)
                } else if case .permission(let command, _) = request {
                    Text(command)
                        .font(AuroraFont.mono(10.5, relativeTo: .caption2))
                        .foregroundStyle(Aurora.text3)
                        .lineLimit(1)
                        .privacySensitive()
                } else {
                    Text(request.status)
                        .font(AuroraFont.ui(11, .medium, relativeTo: .caption2))
                        .foregroundStyle(request.tint)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 9)
            .overlay(alignment: .top) { Rectangle().fill(Aurora.widgetDivider).frame(height: 1) }
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Nobody waits: a check, "All clear", and what the rest is doing. A tap opens the list.
private struct NeedsYouAllClear: View {
    let snapshot: WidgetSnapshot
    let date: Date
    let family: WidgetFamily

    var body: some View {
        Group {
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    StateDisc(systemImage: "checkmark", tint: Aurora.done)
                        .padding(.top, 14)
                    title.padding(.top, 10)
                    message.padding(.top, 2)
                    Spacer(minLength: 0)
                    footer
                }
                .padding(15)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Spacer(minLength: 6)
                    HStack(spacing: 14) {
                        StateDisc(systemImage: "checkmark", tint: Aurora.done, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            title
                            message
                        }
                    }
                    Spacer(minLength: 6)
                    footer
                }
                .padding(.vertical, 15)
                .padding(.horizontal, 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(AtelierLink.needs(computer: snapshot.computer.id).url)
        .widgetChrome(.clear, family: family)
    }

    private var header: some View {
        HStack {
            WidgetLabel("Needs you")
            Spacer(minLength: 6)
            WidgetMark()
        }
    }

    private var title: some View {
        Text("All clear")
            .font(AuroraFont.ui(17, .semibold, relativeTo: .headline))
            .foregroundStyle(Aurora.text)
    }

    private var message: some View {
        Text("Nobody is waiting for you")
            .font(AuroraFont.ui(11.5, relativeTo: .caption))
            .foregroundStyle(Aurora.text3)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
    }

    @ViewBuilder
    private var footer: some View {
        if snapshot.isStale(at: date) {
            UpdatedNote(snapshot: snapshot, date: date)
        } else {
            Text(restLine(snapshot))
                .font(AuroraFont.mono(10.5, relativeTo: .caption2))
                .foregroundStyle(Aurora.text3)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

// MARK: Medium

/// One waiting request: who asks, what, and the answer right there (Allow / Deny for a permission with its wait,
/// Answer for a question, Open otherwise); the arrow moves on to the next one.
struct NeedsYouMedium: View {
    let entry: SnapshotEntry
    let family: WidgetFamily

    var body: some View {
        if let snapshot = entry.snapshot {
            if let item = snapshot.request(at: entry.requestIndex) {
                request(item, in: snapshot)
                    .widgetURL(AtelierLink.open(computer: snapshot.computer.id, session: item.id).url)
                    .widgetChrome(.waiting, family: family)
            } else {
                NeedsYouAllClear(snapshot: snapshot, date: entry.date, family: family)
            }
        } else {
            PairYourMac(widget: "Needs you", family: family)
        }
    }

    private func request(_ item: WidgetSnapshot.Item, in snapshot: WidgetSnapshot) -> some View {
        let request = WaitingRequest(item)
        let total = snapshot.count(.needs)
        let project = snapshot.project(item.project)?.name
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(Aurora.waiting).frame(width: 6, height: 6)
                WidgetLabel("Needs you", color: Aurora.waiting)
                Spacer(minLength: 6)
                if snapshot.isStale(at: entry.date) {
                    UpdatedNote(snapshot: snapshot, date: entry.date)
                        .padding(.trailing, 4)
                }
                if total > 1 {
                    Text("\(snapshot.position(of: entry.requestIndex) + 1) of \(total)")
                        .font(AuroraFont.mono(10.5, relativeTo: .caption2))
                        .foregroundStyle(Aurora.text3)
                        .lineLimit(1)
                        .fixedSize()
                    NextRequestArrow()
                }
            }
            .frame(height: 18)

            HStack(spacing: 11) {
                WidgetAvatar(item: item, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(AuroraFont.ui(14, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.text)
                        .lineLimit(1)
                        .privacySensitive()
                    Text([project, request.status].compactMap { $0 }.joined(separator: " · "))
                        .font(AuroraFont.ui(11.5, relativeTo: .caption))
                        .foregroundStyle(Aurora.text3)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(WidgetTime.short(item.enteredAt, at: entry.date))
                    .font(AuroraFont.mono(10.5, relativeTo: .caption2))
                    .foregroundStyle(Aurora.text3)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(height: 36)

            RequestWell(request: request, computer: snapshot.computer.id, session: item.id)
                .padding(.top, 2)
        }
        .padding(.vertical, 15)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The arrow to the next request: it moves the widget on in place, without opening the app (`NextRequestIntent`).
private struct NextRequestArrow: View {
    var body: some View {
        Button(intent: NextRequestIntent()) {
            Circle()
                .fill(Aurora.widgetControl)
                .overlay {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Aurora.text2)
                }
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Next request")
    }
}

/// The request in its well, with its answer.
private struct RequestWell: View {
    let request: WaitingRequest
    let computer: UUID
    let session: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: request.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(request.tint)
                .frame(width: 16)
                .accessibilityHidden(true)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .padding(.leading, 12)
        .padding(.trailing, 7)
        .frame(height: 52)
        .background {
            RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Aurora.widgetWell)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(request.tint.opacity(0.22), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var content: some View {
        if case .permission(let command, _) = request {
            Text(Self.command(command))
                .font(AuroraFont.mono(12, relativeTo: .footnote))
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
                .accessibilityLabel("Wants to run \(command)")
                .privacySensitive()
        } else {
            Text(request.text)
                .font(AuroraFont.ui(12.5, relativeTo: .footnote))
                .foregroundStyle(Aurora.text)
                .lineLimit(2)
                .lineSpacing(0)
                .privacySensitive()
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch request {
        case .permission(_, let wait):
            HStack(spacing: 8) {
                answer("Deny", .deny, wait: wait, primary: false)
                answer("Allow", .allow, wait: wait, primary: true)
            }
        case .question:
            Link(destination: AtelierLink.open(computer: computer, session: session).url) {
                WellButton(title: "Answer", primary: true)
            }
        case .error, .other:
            Link(destination: AtelierLink.open(computer: computer, session: session).url) {
                WellButton(title: "Open", primary: true)
            }
        }
    }

    private func answer(_ title: String, _ choice: PermissionChoice, wait: String, primary: Bool) -> some View {
        Link(destination: AtelierLink.answer(computer: computer, session: session, wait: wait, choice: choice).url) {
            WellButton(title: title, primary: primary)
        }
    }

    /// The tool in amber, then its arguments: "**Bash** npm test".
    private static func command(_ command: String) -> AttributedString {
        let parts = command.split(separator: " ", maxSplits: 1)
        var tool = AttributedString(parts.first.map(String.init) ?? command)
        tool.foregroundColor = Aurora.waiting
        tool.font = AuroraFont.mono(12, .semibold, relativeTo: .footnote)
        guard parts.count > 1 else { return tool }
        return tool + AttributedString(" " + parts[1])
    }
}

/// A capsule in the well: the brand gradient for the answer that moves on, a quiet veil for Deny.
private struct WellButton: View {
    let title: String
    let primary: Bool

    var body: some View {
        Text(title)
            .font(AuroraFont.ui(13.5, .semibold, relativeTo: .subheadline))
            .foregroundStyle(primary ? Aurora.onBrand : Aurora.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, primary ? 17 : 15)
            .frame(height: 38)
            .background {
                if primary {
                    Capsule().fill(Aurora.brand)
                        .shadow(color: Aurora.pink.opacity(0.45), radius: 6, y: 4)
                } else {
                    Capsule().fill(Aurora.widgetControl)
                        .overlay { Capsule().strokeBorder(Aurora.widgetControl, lineWidth: 1) }
                }
            }
    }
}
