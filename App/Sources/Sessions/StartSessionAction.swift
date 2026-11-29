import AtelierCore
import SwiftUI

/// Starts a Claude session or a terminal at once where a head says (a tap on its "+", its "+" held, or the head's own
/// context menu), as the New session sheet's Start would with that place and account chosen. The sessions screen
/// provides it (`SessionsStack`) and owns what follows the computer's answer: the spark from that "+", then the session
/// opening, only if the person stayed.
struct StartSessionAction: Sendable {
    /// `account` nil: the one the place suggests (`NewSessionContext.suggestedAccount`).
    let start: @MainActor (_ target: NewSessionTarget, _ account: Account?) -> Void

    @MainActor func callAsFunction(_ target: NewSessionTarget, account: Account? = nil) {
        start(target, account)
    }
}

extension EnvironmentValues {
    /// Set by the sessions screen; nil elsewhere, where nothing starts.
    @SwiftUI.Entry var startSession: StartSessionAction? = nil
}

extension NewSessionTarget {
    /// The accessibility identifier of the "+" on the head of `owner`, a project or one of its places.
    static func plus(of owner: String) -> String { "plus-\(owner)" }
}

extension NewSessionContext {
    /// The choices over what `connection` lists now, its places as its sidebar shows them: activities shown or not as
    /// Atelier's switch says now, over layouts a window sent before that changed (`SidebarArrangement.arrange`).
    @MainActor init(_ connection: ComputerConnection) {
        var layouts = connection.layouts
        if let features = connection.features {
            for project in layouts.keys { layouts[project]?.workspaces?.activities = features.activities }
        }
        self.init(projects: connection.projects, layouts: layouts, sessions: connection.sessions,
                  accounts: connection.accounts)
    }
}
