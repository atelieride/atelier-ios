import Observation

/// What the reader opened in a conversation: the tool rows unfolded (by entry `n`) and the long code blocks shown
/// whole (by their identifier, `entry-<n>-code-<i>`). It lives as long as the screen, so a row scrolled away and back
/// is as it was left.
@MainActor
@Observable
final class ConversationViewState {
    var unfolded: Set<Int> = []
    var expandedCode: Set<String> = []
    /// The cards whose plan is shown whole, by the card's page (`CardRow.page`).
    var expandedPlans: Set<String> = []

    func togglePlan(_ page: String) {
        if expandedPlans.remove(page) == nil { expandedPlans.insert(page) }
    }

    /// Told the row's id (`entry-<n>`) just before the reader unfolds or folds something in it, so the list keeps
    /// that row where it is rather than the bottom.
    @ObservationIgnored var willChange: ((String) -> Void)?

    func toggleUnfolded(_ n: Int) {
        willChange?("entry-\(n)")
        if unfolded.remove(n) == nil { unfolded.insert(n) }
    }

    func toggleCode(_ id: String) {
        // `entry-<n>-code-<i>`, or `entry-<n>-quote-<b>-code-<i>` inside a quote: the row is `entry-<n>`.
        if let row = id.prefixMatch(of: /entry-\d+/) { willChange?(String(row.output)) }
        if expandedCode.remove(id) == nil { expandedCode.insert(id) }
    }
}
