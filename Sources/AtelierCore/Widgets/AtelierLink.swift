import Foundation

/// A link into the app from outside it: widgets, controls and shortcuts can't act themselves, so each tap opens one.
///
///     atelier://open?c=<computer>&s=<session>
///     atelier://needs?c=<computer>
///     atelier://new?c=<computer>&p=<project>&k=claude|terminal&a=<account>
///     atelier://answer?c=<computer>&s=<session>&w=<wait>&choice=allow|deny
///     atelier://usage?c=<computer>
///
/// Query values are percent-encoded. `c` may be left out of `needs`, `new` and `usage` (the computer the app shows),
/// `a` out of `new` (the default account), `p` out of `new` too (the app asks which project). Pairing links
/// (`atelier://pair`) are `PairingInvite`s, not these.
public enum AtelierLink: Equatable, Sendable {
    /// A session's terminal.
    case open(computer: UUID, session: String)
    /// The list, with what waits for the person on top.
    case needs(computer: UUID?)
    /// Starts a session or a terminal in a project, then opens it. An empty `project` asks in the app: the New
    /// session sheet opens and nothing starts by itself.
    case new(computer: UUID?, project: String, kind: SessionKind, account: String?)
    /// Allow or deny the permission request `wait` of a session.
    case answer(computer: UUID, session: String, wait: String, choice: PermissionChoice)
    /// Every Claude account's limits.
    case usage(computer: UUID?)

    static let scheme = "atelier"

    /// The link a URL holds; nil for pairing links, other links, and links missing what they need.
    public static func parse(_ url: URL) -> AtelierLink? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == scheme,
              let host = components.host?.lowercased(),
              components.path.isEmpty || components.path == "/"
        else { return nil }

        var fields: [String: String] = [:]
        for item in components.queryItems ?? [] {
            // A field given twice could make two readers see two different links.
            guard fields[item.name] == nil else { return nil }
            fields[item.name] = item.value ?? ""
        }
        // An empty field is an absent one.
        func value(_ name: String) -> String? {
            fields[name].flatMap { $0.isEmpty ? nil : $0 }
        }
        // Absent: nil. Named but unreadable: .some(nil), refused rather than read as "the computer shown".
        let computer = value("c").map(UUID.init(uuidString:))

        switch host {
        case "open":
            guard let id = computer ?? nil, let session = value("s") else { return nil }
            return .open(computer: id, session: session)
        case "needs":
            guard computer != .some(nil) else { return nil }
            return .needs(computer: computer ?? nil)
        case "new":
            guard computer != .some(nil),
                  let kind = value("k").flatMap(SessionKind.init(rawValue:)) else { return nil }
            return .new(computer: computer ?? nil, project: value("p") ?? "", kind: kind, account: value("a"))
        case "answer":
            guard let id = computer ?? nil, let session = value("s"), let wait = value("w"),
                  let choice = value("choice").flatMap(PermissionChoice.init(rawValue:)) else { return nil }
            return .answer(computer: id, session: session, wait: wait, choice: choice)
        case "usage":
            guard computer != .some(nil) else { return nil }
            return .usage(computer: computer ?? nil)
        default:
            return nil
        }
    }

    public var url: URL {
        let host: String
        let fields: [(String, String?)]
        switch self {
        case .open(let computer, let session):
            host = "open"
            fields = [("c", computer.uuidString), ("s", session)]
        case .needs(let computer):
            host = "needs"
            fields = [("c", computer?.uuidString)]
        case .new(let computer, let project, let kind, let account):
            host = "new"
            fields = [("c", computer?.uuidString), ("p", project.isEmpty ? nil : project), ("k", kind.rawValue), ("a", account)]
        case .answer(let computer, let session, let wait, let choice):
            host = "answer"
            fields = [("c", computer.uuidString), ("s", session), ("w", wait), ("choice", choice.rawValue)]
        case .usage(let computer):
            host = "usage"
            fields = [("c", computer?.uuidString)]
        }
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = host
        let items = fields.compactMap { name, value in
            value.map { URLQueryItem(name: name, value: $0.addingPercentEncoding(withAllowedCharacters: Self.plain)) }
        }
        components.percentEncodedQueryItems = items.isEmpty ? nil : items
        // Every part is either fixed or percent-encoded: the URL always forms.
        return components.url!
    }

    /// What a query value keeps as is; everything else is percent-encoded, `&`, `=`, `+`, `/` and spaces included.
    private static let plain = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}
