import AtelierCore
import SwiftUI
import UIKit

/// What one row of the conversation list draws.
enum RowContent: Hashable {
    /// `place`: where a tool entry sits in its run of tool entries. `waiting`: the card is about it.
    case entry(Entry, place: GroupPlace, waiting: Bool)
    case pending(PendingPrompt)
    case top(ConversationRow.Top)
    /// While Claude works. `since`: when the work began (`ConversationStream.workingSince`), in milliseconds since
    /// 1970; `detail`: what Claude is doing, as the session says it ("Edit README.md").
    case working(since: Double?, detail: String?)
    /// What Claude Code asks, the list's last row (`CardCell`, hosted with the session's dialog).
    case card(CardRow)

    /// What each of `rows` draws, by its id. `waitingFor`: the entry the card is about; `card`: the card.
    static func make(rows: [ConversationRow], entries: [Entry], pending: [PendingPrompt], waitingFor: Int?,
                     detail: String?, since: Double?, card: CardRow? = nil) -> [String: RowContent] {
        let places = ConversationRows.places(entries)
        var content: [String: RowContent] = [:]
        content.reserveCapacity(rows.count)
        for entry in entries {
            content[ConversationRow(kind: .entry(entry.n)).id] = .entry(entry, place: places[entry.n] ?? .alone,
                                                                         waiting: entry.n == waitingFor)
        }
        for prompt in pending {
            content[ConversationRow(kind: .pending(prompt.id)).id] = .pending(prompt)
        }
        for row in rows {
            switch row.kind {
            case .top(let top): content[row.id] = .top(top)
            case .working: content[row.id] = .working(since: since, detail: detail)
            case .card: if let card { content[row.id] = .card(card) }
            case .entry, .pending: break
            }
        }
        return content
    }
}

/// The conversation as a native list: UIKit's collection view with SwiftUI cells, so it scrolls with UIKit's own
/// physics. It opens at the bottom and stays there while entries come if the reader is there; it asks for older
/// pages near the top and keeps the reader's place when they come in above, or when the style changes and every row
/// is drawn again; every update waits while the list is dragged or gliding. The card of what Claude Code asks is its
/// last row: it comes into view from its top when it shows while the reader is at the bottom (or a new page of it
/// while it is in view), and stays out of the way of a reader further up, who hears of it through `cardAway`.
struct ConversationList: UIViewControllerRepresentable {
    var rows: [ConversationRow]
    var content: [String: RowContent]
    var style: ConversationStyle
    var state: ConversationViewState
    var loadOlder: () -> Void
    /// An older page can be asked for now: the conversation is followed and the computer online. The list asks only
    /// then, and asks again once it is back.
    var olderReachable: Bool
    /// The reader is at the bottom (within 24 pt of it).
    @Binding var bottom: Bool
    /// Entries that came while the reader was away from the bottom.
    @Binding var unseen: Int
    /// A new value scrolls to the bottom.
    var scrollRequest: Int
    /// What the card acts on.
    var card: CardHost
    /// A card shows, and the reader is scrolled away from it.
    @Binding var cardAway: Bool
    /// A new value brings the card into view.
    var cardRequest: Int

    func makeUIViewController(context: Context) -> ConversationListController {
        ConversationListController()
    }

    func updateUIViewController(_ controller: ConversationListController, context: Context) {
        controller.take(self)
    }
}

final class ConversationListController: UIViewController, UICollectionViewDelegate {
    /// At the bottom: within this many points of it.
    static let bottomSlack: CGFloat = 24
    /// Older entries are asked for once the top is this close.
    static let olderReach: CGFloat = 600
    /// An animated scroll is over once the list has been still this long, even if UIKit never says so (it can drop
    /// one when the view leaves the window): updates held for it go in then. A scroll in progress never is.
    static let stillness: CFTimeInterval = 0.25
    /// The status bar's scroll to the top ends only when UIKit says so (`scrollViewDidScrollToTop`): it takes up to
    /// 1.7 s, can be still for a while on the way, and puts the list back at the top as it ends, over a page that
    /// went in meanwhile. This long still is only a safety net.
    static let stillnessToTop: CFTimeInterval = 2

    private static let topID = ConversationRow(kind: .top(.more)).id
    private static let cardID = ConversationRow(kind: .card).id
    /// The card counts as in view once this much of it shows (all of it, if smaller).
    static let cardSeen: CGFloat = 60

    /// The list as SwiftUI last gave it.
    private var list: ConversationList?
    private var collectionView: ListView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var state = ConversationViewState()
    /// What the list shows: the rows' ids in order, and what each draws.
    private var shownIDs: [String] = []
    private var shownContent: [String: RowContent] = [:]
    /// How the rows shown are drawn.
    private var shownStyle = ConversationStyle.conversation
    /// An update came while the list moved: it is applied once it stops.
    private var held = false
    /// Placed at the bottom once, before it first shows.
    private var positioned = false
    /// The list is being placed at the bottom: the layout passes the placing runs don't start it again from inside.
    private var placing = false
    /// The reader is at the bottom: what comes keeps the list there. Every scroll but the list's own decides it.
    /// While text is selected the list holds still: `stuck` reads false, and what is written to it goes to
    /// `stuckBeforeSelection`, where the list goes back to once the selection ends.
    private var stuck: Bool {
        get { !selecting && keptToBottom }
        set { if selecting { stuckBeforeSelection = newValue } else { keptToBottom = newValue } }
    }
    private var keptToBottom = true
    /// The list is moving itself (its own offset writes, inset changes, updates): a scroll then isn't the reader's.
    private var ownMoves = 0
    /// An animated scroll: the list's own (to the bottom, revealing a detail), UIKit's back into the content after
    /// it shrank under the offset (rows taking their real height), or the status bar's to the top.
    private enum Glide { case toBottom, toCard, reveal, adjust, toTop }
    private var gliding: Glide?
    private var glideToken = 0
    /// When the list last moved, by anyone.
    private var lastScroll: CFTimeInterval = 0
    /// A scroll that never starts (the list already there) ends its glide after this long.
    static let neverStarted: CFTimeInterval = 1
    /// The row the reader just unfolded or folded, and the rows on screen then: once it has its new height, the
    /// reader's place is kept and the row's detail scrolled into view.
    private var reading: (row: String, anchors: [Anchor], token: Int)?
    private var readingToken = 0
    private var scrollRequest: Int?
    private var cardRequest: Int?
    private var cardHost: CardHost?
    /// Where the glide to the card is headed: the list aims again when its height changes on the way.
    private var cardTarget: CGFloat?
    private var newestEntry: Int?
    private var unseen = 0
    /// Older entries were asked for under the top row shown. Each update from SwiftUI with the top row still `.more`
    /// lets the list ask again: an ask that didn't take changes nothing, so it never comes back as an update.
    private var askedOlder = false
    /// `ConversationList.olderReachable` as last given. It turning true is an update of its own, which asks again.
    private var olderReachable = false
    private var published: (bottom: Bool, unseen: Int, cardAway: Bool)?
    private var publishing = false
    private var laidOut: (content: CGFloat, bounds: CGFloat) = (0, 0)
    /// The list changed height with the reader at the bottom (the composer going or coming, or growing):
    /// the layout at the new height keeps the bottom in view. UIKit can move the offset inside that layout, before the
    /// list hears of the new height, and such a scroll mustn't decide that the reader left the bottom.
    private var keepsBottom = false
    /// Text in the list is selected (`TextSelection`): the list holds still meanwhile, as for a reader further up.
    private var selecting = false
    /// Whether the list keeps to the bottom while text is selected (`stuck` as it was, and as written since): it goes
    /// back there once the selection ends.
    private var stuckBeforeSelection = false
    /// The reader moved the list, or unfolded or folded a row, while text was selected: the list stays where they
    /// left it once the selection ends.
    private var scrolledWhileSelecting = false
    /// A card came, or showed a new page, while text was selected, that the list would have brought into view: it
    /// comes into view once the selection ends.
    private var cardWhileSelecting = false
    /// The list's height when the selection began: taller once it ends, the keyboard went for it.
    private var heightWhenSelecting: CGFloat = 0
    /// The selection ended with the keyboard down for it: the list still holds a moment, until its height settles.
    private var settling = false
    /// A tap anywhere in the list but on the selected text clears the selection.
    private var tapOutside: UITapGestureRecognizer!
    /// The view a tap that may clear the selection first landed on.
    private weak var tapLandedOn: UIView?
    /// Bumped as a selection begins: the wait of one that ended a moment ago (`settling`) is over.
    private var settleToken = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let collectionView = ListView(frame: view.bounds, collectionViewLayout: Self.layout())
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.selfSizingInvalidation = .enabledIncludingConstraints
        collectionView.keyboardDismissMode = .interactive
        collectionView.allowsSelection = false
        collectionView.alwaysBounceVertical = true
        collectionView.accessibilityIdentifier = "conversation-list"
        collectionView.delegate = self
        // Hidden until it is placed at the bottom.
        collectionView.alpha = 0
        collectionView.onLayout = { [weak self] in self?.listDidLayout() }
        collectionView.onAdjustment = { [weak self] in self?.adjusting() }
        collectionView.onResize = { [weak self] old in self?.resized(from: old) }
        collectionView.onWillGrow = { [weak self] in self?.holdForAPress() }
        // The tap still reaches what it landed on (a tool row unfolds, a link opens).
        tapOutside = UITapGestureRecognizer(target: self, action: #selector(tappedOutsideSelection))
        tapOutside.cancelsTouchesInView = false
        tapOutside.delaysTouchesEnded = false
        tapOutside.delegate = self
        collectionView.addGestureRecognizer(tapOutside)
        view.addSubview(collectionView)
        self.collectionView = collectionView

        let rowCell = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            self?.configure(cell, id)
        }
        let topCell = UICollectionView.CellRegistration<TopCell, String> { [weak self] cell, _, id in
            self?.configure(cell, id)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, path, id in
            id == Self.topID
                ? collectionView.dequeueConfiguredReusableCell(using: topCell, for: path, item: id)
                : collectionView.dequeueConfiguredReusableCell(using: rowCell, for: path, item: id)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self], action: #selector(textSizeChanged))
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // The list on screen hears what is selected in it.
        TextSelection.shared.onChange = { [weak self] up in self?.selectionChanged(up) }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // An animated scroll cut short by leaving the screen holds nothing back once the list shows again.
        if gliding != nil {
            gliding = nil
            stopped()
        }
    }

    /// One row, one item: each cell has its own space above, so runs of tool rows join into one card.
    private static func layout() -> UICollectionViewCompositionalLayout {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(64))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 0
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 12, trailing: 16)
        return UICollectionViewCompositionalLayout(section: section)
    }

    private func configure(_ cell: UICollectionViewCell, _ id: String) {
        guard let content = shownContent[id] else { return }
        let state = state
        let style = shownStyle
        if case .card(let row) = content, let host = cardHost {
            // The plan unfolding keeps the card where the reader has it, as a tool row unfolding does; whether it is
            // shown whole lives in the screen's view state, so the card scrolled away and back (its cell reused
            // meanwhile) shows it as it was left.
            let willChange: () -> Void = { [weak self] in self?.readerChanges(Self.cardID) }
            let plan = PlanKeeper(state: state, page: row.page)
            cell.contentConfiguration = UIHostingConfiguration {
                CardCell(row: row, style: style, host: host)
                    .environment(\.cardWillChange, willChange)
                    .environment(\.planKeeper, plan)
                    .id(id)
            }
            .margins(.all, 0)
            .minSize(width: 0, height: 0)
            return
        }
        cell.contentConfiguration = UIHostingConfiguration {
            // A cell another row used before starts afresh.
            switch style {
            case .conversation: ConversationCell(content: content, state: state).id(id)
            case .terminal: TerminalCell(content: content, state: state).id(id)
            }
        }
        .margins(.all, 0)
        .minSize(width: 0, height: 0)
    }

    // MARK: Updates

    func take(_ list: ConversationList) {
        loadViewIfNeeded()
        self.list = list
        state = list.state
        state.willChange = { [weak self] row in self?.readerChanges(row) }
        collectionView.accessibilityValue = list.style.rawValue
        cardHost = list.card
        let askedDown = scrollRequest.map { $0 != list.scrollRequest } ?? false
        scrollRequest = list.scrollRequest
        let askedCard = cardRequest.map { $0 != list.cardRequest } ?? false
        cardRequest = list.cardRequest
        olderReachable = list.olderReachable
        if case .top(.more)? = list.content[Self.topID] { askedOlder = false }
        update()
        if askedDown || askedCard, positioned, selecting || settling {
            // The reader moves on from what was selected (a pill's tap): the list lets go of it, and of the room it
            // kept under the content, before it goes.
            scrolledWhileSelecting = true
            TextSelection.shared.clear()
            if selecting { selectionEnded(now: true) } else { settling = false; letGo() }
        }
        if askedDown, positioned {
            stuck = true
            scrollToBottom(animated: true)
        }
        if askedCard, positioned { showCard(animated: true) }
        askForOlderIfNear()
    }

    private var moving: Bool {
        collectionView.isDragging || collectionView.isDecelerating || gliding != nil
    }

    private func update() {
        guard let list else { return }
        if moving {
            // What is shown stays while the list moves; only something new waits for it to stop.
            held = list.rows.map(\.id) != shownIDs || list.content != shownContent || list.style != shownStyle
            return
        }
        held = false
        apply(list)
        // Also when nothing changed: an ask that waited for the list to stop goes out now.
        askForOlderIfNear()
    }

    private func apply(_ list: ConversationList) {
        let ids = list.rows.map(\.id)
        let content = list.content
        let restyled = list.style != shownStyle
        guard ids != shownIDs || content != shownContent || restyled else { return }
        // A new style draws every row again; otherwise only the rows whose content changed.
        let changed = ids.filter { id in shownContent[id].map { restyled || $0 != content[id] } ?? false }
        let entries = list.rows.compactMap { row -> Int? in
            if case .entry(let n) = row.kind { n } else { nil }
        }
        let appended = newestEntry.map { newest in entries.filter { $0 > newest }.count } ?? 0
        let anchors = positioned && !stuck ? visibleAnchors() : []
        // A card that just showed, or shows a new page or steps back to its title row, comes into view if the reader
        // is at the bottom or has it in view; a reader further up stays where they are.
        let oldCard = Self.card(in: shownContent)
        let newCard = Self.card(in: content)
        let cardChanged = newCard.map { new in oldCard.map { $0.page != new.page || $0.armed != new.armed } ?? true }
            ?? false
        // While text is selected the list holds still: a card it would have followed comes into view once the
        // selection ends.
        let wouldFollowCard = cardChanged && positioned
            && ((selecting ? stuckBeforeSelection : stuck) || (oldCard != nil && cardInView))
        if selecting, wouldFollowCard { cardWhileSelecting = true }
        let followsCard = wouldFollowCard && !selecting
        shownIDs = ids
        shownContent = content
        shownStyle = list.style
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(ids)
        snapshot.reconfigureItems(changed)
        itself {
            // The rows measured in the other style, off screen too, are measured again as they come in.
            if restyled { collectionView.collectionViewLayout.invalidateLayout() }
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        newestEntry = entries.max() ?? newestEntry
        guard positioned else {
            positionAtBottom()
            return
        }
        if followsCard {
            // A card that just came glides in; a page changing or the card stepping back is put in place at once.
            showCard(animated: oldCard == nil)
        } else if stuck {
            scrollToBottom(animated: appended > 0)
        } else if restore(anchors) || anchors.isEmpty {
            unseen += appended
        } else {
            // Nothing the reader saw is left (another conversation replaced it): its newest entry shows.
            stuck = true
            scrollToBottom(animated: false)
        }
        reportPosition()
        askForOlderIfNear()
    }

    // MARK: Positions

    /// A row on screen and how far below the list's top edge it starts.
    private struct Anchor {
        let id: String
        let offset: CGFloat
    }

    /// Runs `move` as the list's own: the scrolls it causes aren't the reader's.
    private func itself(_ move: () -> Void) {
        ownMoves += 1
        defer { ownMoves -= 1 }
        move()
    }

    private func setOffset(_ y: CGFloat) {
        itself { collectionView.contentOffset.y = y }
    }

    /// Starts an animated scroll; updates wait until it ends, or, if UIKit never says it did, until the list has
    /// moved and then been still for `stillness` (`stillnessToTop` for the status bar's, which starts a moment after
    /// it is asked for).
    private func glide(_ kind: Glide, to y: CGFloat? = nil) {
        gliding = kind
        glideToken += 1
        let token = glideToken
        let start = CACurrentMediaTime()
        let still = kind == .toTop ? Self.stillnessToTop : Self.stillness
        let unstarted = kind == .toTop ? Self.stillnessToTop : Self.neverStarted
        if let y { collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: y), animated: true) }
        Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(Self.stillness))
                guard let self, self.glideToken == token, self.gliding != nil else { return }
                let now = CACurrentMediaTime()
                let started = self.lastScroll > start
                guard started ? now - self.lastScroll >= still : now - start >= unstarted else { continue }
                self.glideEnded(kind)
                return
            }
        }
    }

    /// The rows on screen, top first (the top row aside: an older page comes in under it).
    private func visibleAnchors() -> [Anchor] {
        let top = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        return collectionView.indexPathsForVisibleItems.sorted().compactMap { path in
            guard let id = dataSource.itemIdentifier(for: path), id != Self.topID,
                  let frame = collectionView.layoutAttributesForItem(at: path)?.frame, frame.maxY > top else {
                return nil
            }
            return Anchor(id: id, offset: frame.minY - collectionView.contentOffset.y)
        }
    }

    /// Puts the first row still shown where it was: what came in above doesn't move the reader. False when none of
    /// them is left.
    @discardableResult
    private func restore(_ anchors: [Anchor]) -> Bool {
        itself { collectionView.layoutIfNeeded() }
        guard let anchor = anchors.first(where: { dataSource.indexPath(for: $0.id) != nil }),
              let path = dataSource.indexPath(for: anchor.id) else { return false }
        // Twice: rows laid out at the new place can take their real height and move the anchor again.
        for _ in 0..<2 {
            guard let frame = collectionView.layoutAttributesForItem(at: path)?.frame else { break }
            // While text is selected the row goes back where it was even past the content's new end (a row gone
            // below it): the list makes room for it there.
            collectionView.keepReachable(frame.minY - anchor.offset)
            let y = min(max(frame.minY - anchor.offset, -collectionView.adjustedContentInset.top), bottomOffset)
            if abs(collectionView.contentOffset.y - y) < 0.5 { break }
            setOffset(y)
            itself { collectionView.layoutIfNeeded() }
        }
        return true
    }

    private var bottomOffset: CGFloat {
        let inset = collectionView.adjustedContentInset
        return max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
    }

    private var atBottom: Bool {
        bottomOffset - collectionView.contentOffset.y <= Self.bottomSlack
    }

    private static func card(in content: [String: RowContent]) -> CardRow? {
        if case .card(let row)? = content[cardID] { row } else { nil }
    }

    /// Where the card shows from its top: the bottom when all of it fits above it, else its top under the list's top
    /// edge (a card taller than the screen, at the largest text), the entry it is about above it when that is the row
    /// right above and takes at most a third of the screen. Nil without a card.
    private var cardOffset: CGFloat? {
        guard let path = dataSource.indexPath(for: Self.cardID),
              let frame = collectionView.layoutAttributesForItem(at: path)?.frame else { return nil }
        let inset = collectionView.adjustedContentInset
        var top = frame.minY
        let above = IndexPath(item: path.item - 1, section: path.section)
        if path.item > 0, let id = dataSource.itemIdentifier(for: above), case .entry(_, _, true)? = shownContent[id],
           let entry = collectionView.layoutAttributesForItem(at: above)?.frame,
           frame.minY - entry.minY <= (collectionView.bounds.height - inset.top - inset.bottom) / 3 {
            top = entry.minY
        }
        return max(-inset.top, min(bottomOffset, top - inset.top))
    }

    /// The card shows enough of itself to be seen (`cardSeen`, or all of it), the room above it in its row aside.
    /// True without a card.
    private var cardInView: Bool {
        guard let path = dataSource.indexPath(for: Self.cardID) else { return true }
        guard let frame = collectionView.layoutAttributesForItem(at: path)?.frame else { return false }
        let card = frame.minY + CardCell.spaceAbove(shownStyle)
        let inset = collectionView.adjustedContentInset
        let top = collectionView.contentOffset.y + inset.top
        let bottom = collectionView.contentOffset.y + collectionView.bounds.height - inset.bottom
        let shown = min(frame.maxY, bottom) - max(card, top)
        return shown >= min(frame.maxY - card, Self.cardSeen) - 0.5
    }

    /// A card shows and the reader is scrolled away from it.
    private var cardAway: Bool {
        dataSource.indexPath(for: Self.cardID) != nil && !cardInView
    }

    /// Brings the card into view from its top (`cardOffset`); the list keeps to the bottom if that is where it went.
    private func showCard(animated: Bool) {
        itself { collectionView.layoutIfNeeded() }
        guard let target = cardOffset else { return }
        stuck = bottomOffset - target <= Self.bottomSlack
        if animated, !UIAccessibility.isReduceMotionEnabled {
            guard abs(collectionView.contentOffset.y - target) > 0.5 else { return }
            cardTarget = target
            glide(.toCard, to: target)
        } else {
            placeAtCard()
        }
    }

    /// Puts the card in place at once, again while the rows laid out there take their real height and move it.
    private func placeAtCard() {
        for _ in 0..<3 {
            guard let target = cardOffset else { return }
            stuck = bottomOffset - target <= Self.bottomSlack
            if abs(collectionView.contentOffset.y - target) < 0.5 { return }
            setOffset(target)
            itself { collectionView.layoutIfNeeded() }
        }
    }

    private func scrollToBottom(animated: Bool) {
        itself { collectionView.layoutIfNeeded() }
        let target = bottomOffset
        guard abs(collectionView.contentOffset.y - target) > 0.5 else { return }
        if animated, !UIAccessibility.isReduceMotionEnabled {
            glide(.toBottom, to: target)
        } else {
            setOffset(target)
        }
    }

    /// UIKit scrolls back into the content, animated, as it shrank under the offset: the list's own glide, not the
    /// reader's, ending at the bottom if the list kept to it.
    private func adjusting() {
        guard positioned, gliding == nil, !collectionView.isTracking, !collectionView.isDecelerating else { return }
        glide(.adjust)
    }

    /// The reader is about to unfold or fold something in `row`.
    private func readerChanges(_ row: String) {
        guard positioned else { return }
        // The reader's place is kept around the row: the end of a selection doesn't take the list from it.
        if selecting { scrolledWhileSelecting = true }
        readingToken += 1
        let token = readingToken
        reading = (row, visibleAnchors(), token)
        // A change that moved nothing (a row with no new height) leaves no anchor behind for a later change.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if self?.reading?.token == token { self?.reading = nil }
        }
    }

    /// Scrolls up just enough for the row's lower part to show, never its top past the list's top edge.
    private func reveal(_ row: String) {
        guard let path = dataSource.indexPath(for: row),
              let frame = collectionView.layoutAttributesForItem(at: path)?.frame else { return }
        let inset = collectionView.adjustedContentInset
        let offset = collectionView.contentOffset.y
        let hidden = frame.maxY - (offset + collectionView.bounds.height - inset.bottom)
        let room = frame.minY - (offset + inset.top)
        let by = min(hidden, room)
        guard by > 0.5 else { return }
        if UIAccessibility.isReduceMotionEnabled {
            setOffset(offset + by)
            stuck = atBottom
        } else {
            glide(.reveal, to: offset + by)
        }
    }

    /// The first rows go straight to the bottom, before the list shows: rows laid out there take their real height,
    /// so it settles in a few passes. The list shows, and counts as placed, only once they are all done.
    private func positionAtBottom() {
        guard !positioned, !placing, !shownIDs.isEmpty, collectionView.window != nil,
              collectionView.bounds.height > 0 else {
            return
        }
        placing = true
        defer { placing = false }
        for _ in 0..<6 {
            itself { collectionView.layoutIfNeeded() }
            fitShortContent()
            let target = bottomOffset
            if abs(collectionView.contentOffset.y - target) < 0.5 { break }
            setOffset(target)
        }
        // A card taller than the screen opens at its top, not scrolled to its last option.
        if let target = cardOffset, bottomOffset - target > Self.bottomSlack { placeAtCard() }
        positioned = true
        collectionView.placed = true
        collectionView.alpha = 1
        laidOut = (collectionView.contentSize.height, collectionView.bounds.height)
        reportPosition()
        askForOlderIfNear()
    }

    /// A conversation shorter than the screen sits at its bottom, by the composer: the room left goes above it.
    private func fitShortContent() {
        let safe = collectionView.safeAreaInsets
        let room = collectionView.bounds.height - safe.top - safe.bottom - collectionView.contentSize.height
        let above = max(0, room).rounded(.down)
        if abs(collectionView.contentInset.top - above) > 0.5 { itself { collectionView.contentInset.top = above } }
    }

    private func listDidLayout() {
        guard positioned else {
            // A pass of the placing itself (its `layoutIfNeeded`) leaves the placing to finish.
            if !placing { positionAtBottom() }
            return
        }
        // While text is selected (and while the list settles after) the room above a short conversation stays as it
        // is: rows coming in below, or the keyboard going, would otherwise move the words selected.
        if !selecting, !settling { fitShortContent() }
        // The glide to the card was aimed before the list took its new height (the composer giving way to the card)
        // or before the rows on the way took theirs: it aims again.
        if gliding == .toCard, let aimed = cardTarget, let target = cardOffset, abs(target - aimed) > 0.5 {
            cardTarget = target
            stuck = bottomOffset - target <= Self.bottomSlack
            glide(.toCard, to: target)
        }
        if keepsBottom {
            keepsBottom = false
            if !moving { stuck = true }
        }
        let now = (content: collectionView.contentSize.height, bounds: collectionView.bounds.height)
        guard now != laidOut else { return }
        laidOut = now
        // A row that grew may hold a new sideways scroll view (an unfolded diff).
        for cell in collectionView.visibleCells { Self.leaveScrollToTop(in: cell.contentView) }
        if let reading, !moving {
            // The reader unfolded or folded a row: it stays where it was, its detail comes into view below it.
            self.reading = nil
            restore(reading.anchors)
            stuck = atBottom
            reveal(reading.row)
        } else if stuck, !moving {
            // Something else changed height (the text size, the keyboard, a row's content): the bottom stays in view.
            let target = bottomOffset
            if abs(collectionView.contentOffset.y - target) > 0.5 { setOffset(target) }
        }
        reportPosition()
        askForOlderIfNear()
    }

    /// Tells SwiftUI whether the reader is at the bottom, how many entries came meanwhile, and whether they are away
    /// from the card, after this pass.
    private func reportPosition() {
        let bottom = atBottom
        if bottom { unseen = 0 }
        // On the list's own way to the card, the card isn't away: no pill comes up for the moment it is still below.
        let away = positioned && gliding != .toCard && cardAway
        guard !publishing,
              published.map({ $0.bottom != bottom || $0.unseen != unseen || $0.cardAway != away }) ?? true else {
            return
        }
        publishing = true
        Task { @MainActor [weak self] in
            guard let self, let list = self.list else { return }
            self.publishing = false
            let placed = self.positioned
            let away = placed && self.gliding != .toCard && self.cardAway
            let now = (bottom: placed ? self.atBottom : true, unseen: self.unseen, cardAway: away)
            self.published = now
            if list.bottom != now.bottom { list.bottom = now.bottom }
            if list.unseen != now.unseen { list.unseen = now.unseen }
            if list.cardAway != now.cardAway { list.cardAway = now.cardAway }
        }
    }

    private func askForOlderIfNear() {
        // While an update waits, what is shown is stale: the older page may be in it already. While the list moves
        // itself (a page going in, the reader's place being put back), the offset passes where the reader never was:
        // the page in a moment ago, not yet under the reader, would ask for the one before. Whoever moved the list
        // asks once it is where it stays.
        guard ownMoves == 0, positioned, olderReachable, !held, !askedOlder, let list,
              case .top(.more)? = shownContent[Self.topID] else { return }
        let fromTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        guard fromTop < Self.olderReach else { return }
        askedOlder = true
        Task { @MainActor in list.loadOlder() }
    }

    /// Every row measures again; the reader keeps their place (or the bottom).
    @objc private func textSizeChanged() {
        let anchors = positioned && !stuck ? visibleAnchors() : []
        itself {
            collectionView.collectionViewLayout.invalidateLayout()
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems(snapshot.itemIdentifiers)
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        guard positioned else { return }
        if stuck { scrollToBottom(animated: false) } else { restore(anchors) }
        askForOlderIfNear()
    }

    // MARK: Scrolling

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        lastScroll = CACurrentMediaTime()
        guard positioned else { return }
        // Any scroll but the list's own is the reader's (a drag, a glide, the status bar, VoiceOver, a keyboard): it
        // decides whether the list keeps to the bottom, once no text is selected.
        if ownMoves == 0, !keepsBottom, gliding == nil || gliding == .toTop {
            if selecting { scrolledWhileSelecting = true } else { stuck = atBottom }
        }
        reportPosition()
        askForOlderIfNear()
    }

    /// The list is about to be laid out at a new height: whether the reader was at the bottom is decided at the old
    /// one. While text is selected it doesn't keep its bottom: the keyboard going as a hold takes the focus leaves the
    /// words held where they were.
    private func resized(from oldHeight: CGFloat) {
        guard positioned, !moving, !selecting else { return }
        let inset = collectionView.adjustedContentInset
        let oldBottom = max(-inset.top, collectionView.contentSize.height + inset.bottom - oldHeight)
        if stuck || oldBottom - collectionView.contentOffset.y <= Self.bottomSlack { keepsBottom = true }
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        guard positioned else { return false }
        // The reader asked for the top: what was selected goes, and what comes meanwhile waits, then goes in above
        // without moving them.
        if selecting { scrolledWhileSelecting = true }
        TextSelection.shared.clear()
        stuck = false
        glide(.toTop)
        return true
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        gliding = nil
        stuck = atBottom
        stopped()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // The reader took over from a scroll the list was animating.
        gliding = nil
        // A drag moves on from what was selected; the room the hold kept goes once it stops.
        if selecting || settling { scrolledWhileSelecting = true }
        settling = false
        TextSelection.shared.clear()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { stopped() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        stopped()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        // The status bar's scroll ends at `scrollViewDidScrollToTop` alone (an animation it cut short ends here).
        guard gliding != .toTop else { return }
        glideEnded(gliding)
    }

    /// An animated scroll is over (UIKit said so, or the list has been still long enough).
    private func glideEnded(_ glide: Glide?) {
        gliding = nil
        switch glide {
        case .toBottom, .adjust:
            // Rows laid out on the way may have grown the list.
            if stuck { scrollToBottom(animated: false) }
        case .toCard:
            // Rows laid out on the way may have moved the card.
            cardTarget = nil
            placeAtCard()
        case .reveal, .toTop, nil:
            stuck = atBottom
        }
        stopped()
    }

    /// The list stopped: the room a selection kept under the content goes, and what came meanwhile goes in, once the
    /// scroll view has let go of the gesture.
    private func stopped() {
        releaseHeldRoom()
        Task { @MainActor [weak self] in
            guard let self, self.held else { return }
            self.update()
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        // A top cell shown again without being asked for (it was just off screen) gets its content back.
        if cell is TopCell, cell.contentConfiguration == nil, let id = dataSource.itemIdentifier(for: indexPath) {
            configure(cell, id)
        }
        Self.leaveScrollToTop(in: cell.contentView)
    }

    /// The status bar's tap scrolls nothing while more than one scroll view on screen may take it: the sideways
    /// scroll views inside rows (code, diffs, tables) leave it to the list.
    private static func leaveScrollToTop(in view: UIView) {
        for subview in view.subviews {
            (subview as? UIScrollView)?.scrollsToTop = false
            leaveScrollToTop(in: subview)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        // The top row's spinner turns for as long as its view lives: off screen, the row lets it go.
        if cell is TopCell { cell.contentConfiguration = nil }
    }

    // MARK: Selection

    /// A selection came up in the list's text, or none is left. None left is decided a turn later: a selection moving
    /// to another text view can say so between the old view letting go and the new one taking it.
    private func selectionChanged(_ up: Bool) {
        if up {
            selectionBegan()
        } else {
            Task { @MainActor [weak self] in
                guard TextSelection.shared.active == nil else { return }
                self?.selectionEnded()
            }
        }
    }

    /// The list holds still, as for a reader further up: what comes goes in without moving it (`stuck` reads false).
    private func selectionBegan() {
        // A selection taking over from another goes on holding the list as it was before the first.
        guard !selecting else { return }
        // Ended a moment ago and still settling, the last hold goes on.
        if !settling {
            stuckBeforeSelection = stuck
            heightWhenSelecting = collectionView.bounds.height
        }
        settling = false
        settleToken += 1
        selecting = true
        scrolledWhileSelecting = false
        cardWhileSelecting = false
        // A height change under way (the keyboard going) no longer keeps the bottom.
        keepsBottom = false
        collectionView.holdsOffset = true
    }

    /// The selection is over. A drag or a glide under way is the reader's: it carries on over the room the hold kept,
    /// which goes once the list stops (`stopped`), and their scrolls decide whether the list keeps to the bottom. A
    /// list taller than when the selection began (the keyboard went for it) lets go a moment later, still holding
    /// meanwhile: the composer taking the focus brings the keyboard back up, which takes that room back by itself,
    /// nothing moving. Otherwise, or `now`, the list lets go at once.
    private func selectionEnded(now: Bool = false) {
        guard selecting else { return }
        selecting = false
        collectionView.holdsOffset = false
        guard positioned else { return }
        if moving || collectionView.isTracking {
            stuck = atBottom
            reportPosition()
            return
        }
        guard !now, collectionView.bounds.height > heightWhenSelecting + 0.5 else { return letGo() }
        settling = true
        stuck = false
        let token = settleToken
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.stillness))
            guard let self, self.settleToken == token, self.settling else { return }
            self.settling = false
            if self.moving || self.collectionView.isTracking { return }
            self.letGo()
        }
    }

    /// The list goes where it would be without the selection: to the card it held back, or to the bottom it kept to,
    /// unless the reader moved it meanwhile.
    private func letGo() {
        fitShortContent()
        if !scrolledWhileSelecting, cardWhileSelecting, cardOffset != nil {
            // The card's place is worked out without the room the hold kept.
            itself { collectionView.releaseRoom() }
            showCard(animated: true)
        } else if !scrolledWhileSelecting, stuckBeforeSelection {
            stuck = true
            itself { collectionView.releaseRoom() }
            scrollToBottom(animated: true)
        } else {
            stuck = atBottom
            releaseHeldRoom()
        }
        reportPosition()
    }

    /// The room the hold kept under the content goes, the list where it stands; one left in that room, or keeping to
    /// the bottom, glides back to the content's end.
    private func releaseHeldRoom() {
        guard !selecting, !settling, collectionView.heldRoom > 0 else { return }
        itself { collectionView.releaseRoom() }
        guard positioned else { return }
        if stuck || collectionView.contentOffset.y > bottomOffset + 0.5 {
            stuck = true
            scrollToBottom(animated: true)
        }
    }

    /// A tap in the list away from the selected text clears the selection.
    @objc private func tappedOutsideSelection() {
        guard let selected = TextSelection.shared.active else { return }
        // On the selected text (or its handles) the tap is the text view's own: it moves or hides the selection. Where
        // the finger landed decides, wherever the text is when it lifts: a hold that selects a word can last while the
        // keyboard goes. A hold on a text drawn until then landed on its box, before the text view it turned into.
        if tapLandedOn?.isDescendant(of: selected) == true { return }
        if let box = tapLandedOn as? SelectableTextBox, box.textView === selected { return }
        TextSelection.shared.clear()
    }

    /// The list is about to grow taller. A hold on its text can be why: UIKit sends the keyboard away as the hold
    /// begins, before it gives the text the focus (and before or after its notice that the keyboard goes), and setting
    /// the taller height pulls a list at its bottom down with the keyboard. The selection begins now, so the list
    /// already holds still as it grows.
    private func holdForAPress() {
        guard positioned, !selecting, TextSelection.shared.active == nil,
              let pressed = Self.textPressedToSelect(in: collectionView) else { return }
        TextSelection.shared.began(pressed)
        // A hold's text takes the focus in the same turn. A press that never takes it (a link's menu, a pointer)
        // selects nothing: the list holds for it no longer than that.
        Task { @MainActor [weak pressed] in
            guard let pressed, TextSelection.shared.active === pressed, !pressed.isFirstResponder else { return }
            TextSelection.shared.ended(pressed)
        }
    }

    /// The selectable text in `view` being pressed to select, if any.
    private static func textPressedToSelect(in view: UIView) -> SelectableTextView? {
        for subview in view.subviews {
            if let text = subview as? SelectableTextView {
                if text.isPressedToSelect { return text }
            } else if let text = textPressedToSelect(in: subview) {
                return text
            }
        }
        return nil
    }
}

extension ConversationListController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === tapOutside { tapLandedOn = touch.view }
        return true
    }

    /// The tap that clears a selection is looked at only while there is one.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer !== tapOutside || TextSelection.shared.active != nil
    }

    /// It recognises alongside every other gesture in the list: rows, buttons and links still get their taps.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === tapOutside
    }
}

/// The collection view, telling its controller after each layout pass (rows take their real height there) and
/// before UIKit scrolls it back into a content that shrank.
private final class ListView: UICollectionView {
    var onLayout: (() -> Void)?
    /// UIKit is about to animate the offset back into the content, which just shrank under it.
    var onAdjustment: (() -> Void)?
    /// The height changed, with the one before: told before UIKit lays the list out at the new one.
    var onResize: ((CGFloat) -> Void)?
    /// The height is about to grow: told first, before the room the offset needs is worked out and before UIKit,
    /// setting the new height, pulls an offset left past the content's end back in.
    var onWillGrow: (() -> Void)?
    /// The controller has placed the list at the bottom: until then it is hidden, and nothing scrolls it animated.
    var placed = false
    private var sizing = false
    /// The list holds its offset (text in it is selected): when the offset would fall past the content's end (the
    /// content shrinking, the list growing taller as the keyboard goes), room goes under the content first, so UIKit
    /// never scrolls the words selected away. The room stays until `releaseRoom`.
    var holdsOffset = false
    /// The room added under the content to keep the offset reachable.
    private(set) var heldRoom: CGFloat = 0
    private var releasing = false

    override var frame: CGRect {
        willSet { if newValue.height > frame.height { heightWillGrow(to: newValue.height) } }
        didSet { if frame.height != oldValue.height { heightChanged(from: oldValue.height) } }
    }

    override var bounds: CGRect {
        willSet { if newValue.height > bounds.height { heightWillGrow(to: newValue.height) } }
        didSet { if bounds.height != oldValue.height { heightChanged(from: oldValue.height) } }
    }

    /// Taller (the keyboard going): the controller hears of it first, then a held offset gets the room it needs.
    private func heightWillGrow(to height: CGFloat) {
        onWillGrow?()
        keepReachable(height: height)
    }

    /// Shorter (the keyboard coming up), the list reaches further down by itself: the room shrinks to what it still
    /// needs, nothing moving. Then the controller hears of the new height.
    private func heightChanged(from oldHeight: CGFloat) {
        if bounds.height < oldHeight, heldRoom > 0 {
            let inset = adjustedContentInset
            let end = max(-inset.top, contentSize.height + inset.bottom - heldRoom - bounds.height)
            let needed = max(0, contentOffset.y - end)
            if needed < heldRoom - 0.5 { setRoom(needed) }
        }
        onResize?(oldHeight)
    }

    override var contentSize: CGSize {
        get { super.contentSize }
        set {
            keepReachable(contentHeight: newValue.height)
            // Setting the size is where UIKit scrolls back into a content that shrank under the offset.
            sizing = true
            defer { sizing = false }
            super.contentSize = newValue
        }
    }

    /// While the offset is held, adds the room under the content that keeps `y` (the offset, by default) reachable at
    /// that height and content.
    func keepReachable(_ y: CGFloat? = nil, height: CGFloat? = nil, contentHeight: CGFloat? = nil) {
        guard holdsOffset else { return }
        let inset = adjustedContentInset
        let end = max(-inset.top, (contentHeight ?? contentSize.height) + inset.bottom - (height ?? bounds.height))
        let missing = (y ?? contentOffset.y) - end
        if missing > 0.5 { setRoom(heldRoom + missing) }
    }

    /// Takes the room back, the offset where it was: past the content's end for a moment, until the controller glides
    /// it back in.
    func releaseRoom() {
        if heldRoom > 0 { setRoom(0) }
    }

    /// Sets the room under the content, the offset where it was. UIKit's own scroll back into the content is refused
    /// meanwhile: once under way, an offset write wouldn't stop it.
    private func setRoom(_ room: CGFloat) {
        let y = contentOffset.y
        releasing = true
        defer { releasing = false }
        contentInset.bottom += room - heldRoom
        heldRoom = room
        if abs(contentOffset.y - y) > 0.5 { contentOffset.y = y }
    }

    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        // Not placed yet, UIKit's animated scroll back into a content that shrank under the offset (rows laid out
        // while the list goes to the bottom, smaller than estimated) jumps there instead. Animated, it would carry on
        // after the list is placed (the list's own offset writes don't stop it), pull it up from the bottom by what
        // the content shrank, and count as the reader's scroll.
        if animated, !placed { return super.setContentOffset(contentOffset, animated: false) }
        if animated, releasing { return }
        if animated, sizing, abs(contentOffset.y - self.contentOffset.y) > 0.5 { onAdjustment?() }
        super.setContentOffset(contentOffset, animated: animated)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

/// The top row's own cells.
private final class TopCell: UICollectionViewCell {}
