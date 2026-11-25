import AtelierCore
import SwiftUI
import UIKit

/// What one row of the conversation list draws.
enum RowContent: Hashable {
    /// `place`: where a tool entry sits in its run of tool entries. `waiting`: the card at the bottom is about it.
    case entry(Entry, place: GroupPlace, waiting: Bool)
    case pending(PendingPrompt)
    case top(ConversationRow.Top)
    /// While Claude works. `since`: the last prompt's time, in milliseconds since 1970; `detail`: what Claude is
    /// doing, as the session says it ("Edit README.md").
    case working(since: Double?, detail: String?)

    /// What each of `rows` draws, by its id. `waitingFor`: the entry the card at the bottom is about.
    static func make(rows: [ConversationRow], entries: [Entry], pending: [PendingPrompt], waitingFor: Int?,
                     detail: String?) -> [String: RowContent] {
        let places = ConversationRows.places(entries)
        let since = entries.last { if case .prompt = $0.body { true } else { false } }?.at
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
            case .entry, .pending: break
            }
        }
        return content
    }
}

/// The conversation as a native list: UIKit's collection view with SwiftUI cells, so it scrolls with UIKit's own
/// physics. It opens at the bottom and stays there while entries come if the reader is there; it asks for older
/// pages near the top and keeps the reader's place when they come in above; every update waits while the list is
/// dragged or gliding.
struct ConversationList: UIViewControllerRepresentable {
    var rows: [ConversationRow]
    var content: [String: RowContent]
    var style: ConversationStyle
    var state: ConversationViewState
    var loadOlder: () -> Void
    /// The reader is at the bottom (within 24 pt of it).
    @Binding var bottom: Bool
    /// Entries that came while the reader was away from the bottom.
    @Binding var unseen: Int
    /// A new value scrolls to the bottom.
    var scrollRequest: Int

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

    private static let topID = ConversationRow(kind: .top(.more)).id

    /// The list as SwiftUI last gave it.
    private var list: ConversationList?
    private var collectionView: ListView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var state = ConversationViewState()
    /// What the list shows: the rows' ids in order, and what each draws.
    private var shownIDs: [String] = []
    private var shownContent: [String: RowContent] = [:]
    /// An update came while the list moved: it is applied once it stops.
    private var held = false
    /// Placed at the bottom once, before it first shows.
    private var positioned = false
    /// The reader is at the bottom: what comes keeps the list there.
    private var stuck = true
    /// A scroll the list animates itself.
    private enum Glide { case toBottom, reveal }
    private var gliding: Glide?
    /// The row the reader just unfolded or folded, and the rows on screen then: once it has its new height, the
    /// reader's place is kept and the row's detail scrolled into view.
    private var reading: (row: String, anchors: [Anchor], token: Int)?
    private var readingToken = 0
    private var scrollRequest: Int?
    private var newestEntry: Int?
    private var unseen = 0
    private var askedOlder = false
    private var published: (bottom: Bool, unseen: Int)?
    private var publishing = false
    private var laidOut: (content: CGFloat, bounds: CGFloat) = (0, 0)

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
        cell.contentConfiguration = UIHostingConfiguration {
            // A cell another row used before starts afresh.
            ConversationCell(content: content, state: state).id(id)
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
        let askedDown = scrollRequest.map { $0 != list.scrollRequest } ?? false
        scrollRequest = list.scrollRequest
        update()
        if askedDown, positioned {
            stuck = true
            scrollToBottom(animated: true)
        }
    }

    private var moving: Bool {
        collectionView.isDragging || collectionView.isDecelerating || gliding != nil
    }

    private func update() {
        guard let list else { return }
        if moving {
            held = true
            return
        }
        held = false
        apply(list)
    }

    private func apply(_ list: ConversationList) {
        let ids = list.rows.map(\.id)
        let content = list.content
        guard ids != shownIDs || content != shownContent else { return }
        let changed = ids.filter { id in shownContent[id].map { $0 != content[id] } ?? false }
        if changed.contains(Self.topID) { askedOlder = false }
        let entries = list.rows.compactMap { row -> Int? in
            if case .entry(let n) = row.kind { n } else { nil }
        }
        let appended = newestEntry.map { newest in entries.filter { $0 > newest }.count } ?? 0
        let anchors = positioned && !stuck ? visibleAnchors() : []
        shownIDs = ids
        shownContent = content
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(ids)
        snapshot.reconfigureItems(changed)
        dataSource.apply(snapshot, animatingDifferences: false)
        newestEntry = entries.max() ?? newestEntry
        guard positioned else {
            positionAtBottom()
            return
        }
        if stuck {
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
        collectionView.layoutIfNeeded()
        guard let anchor = anchors.first(where: { dataSource.indexPath(for: $0.id) != nil }),
              let path = dataSource.indexPath(for: anchor.id) else { return false }
        // Twice: rows laid out at the new place can take their real height and move the anchor again.
        for _ in 0..<2 {
            guard let frame = collectionView.layoutAttributesForItem(at: path)?.frame else { break }
            let y = min(max(frame.minY - anchor.offset, -collectionView.adjustedContentInset.top), bottomOffset)
            if abs(collectionView.contentOffset.y - y) < 0.5 { break }
            collectionView.contentOffset.y = y
            collectionView.layoutIfNeeded()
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

    private func scrollToBottom(animated: Bool) {
        collectionView.layoutIfNeeded()
        let target = bottomOffset
        guard abs(collectionView.contentOffset.y - target) > 0.5 else { return }
        if animated {
            gliding = .toBottom
            collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: target), animated: true)
        } else {
            collectionView.contentOffset.y = target
        }
    }

    /// The reader is about to unfold or fold something in `row`.
    private func readerChanges(_ row: String) {
        guard positioned else { return }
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
        let target = CGPoint(x: collectionView.contentOffset.x, y: offset + by)
        if UIAccessibility.isReduceMotionEnabled {
            collectionView.contentOffset = target
            stuck = atBottom
        } else {
            gliding = .reveal
            collectionView.setContentOffset(target, animated: true)
        }
    }

    /// The first rows go straight to the bottom, before the list shows: rows laid out there take their real height,
    /// so it settles in a few passes.
    private func positionAtBottom() {
        guard !positioned, !shownIDs.isEmpty, collectionView.window != nil, collectionView.bounds.height > 0 else {
            return
        }
        for _ in 0..<6 {
            collectionView.layoutIfNeeded()
            fitShortContent()
            let target = bottomOffset
            if abs(collectionView.contentOffset.y - target) < 0.5 { break }
            collectionView.contentOffset.y = target
        }
        positioned = true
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
        if abs(collectionView.contentInset.top - above) > 0.5 { collectionView.contentInset.top = above }
    }

    private func listDidLayout() {
        guard positioned else {
            positionAtBottom()
            return
        }
        fitShortContent()
        let now = (content: collectionView.contentSize.height, bounds: collectionView.bounds.height)
        guard now != laidOut else { return }
        laidOut = now
        if let reading, !moving {
            // The reader unfolded or folded a row: it stays where it was, its detail comes into view below it.
            self.reading = nil
            restore(reading.anchors)
            stuck = atBottom
            reveal(reading.row)
        } else if stuck, !moving {
            // Something else changed height (the text size, the keyboard, a row's content): the bottom stays in view.
            let target = bottomOffset
            if abs(collectionView.contentOffset.y - target) > 0.5 { collectionView.contentOffset.y = target }
        }
        reportPosition()
    }

    /// Tells SwiftUI whether the reader is at the bottom and how many entries came meanwhile, after this pass.
    private func reportPosition() {
        let bottom = atBottom
        if bottom { unseen = 0 }
        guard !publishing, published.map({ $0.bottom != bottom || $0.unseen != unseen }) ?? true else { return }
        publishing = true
        Task { @MainActor [weak self] in
            guard let self, let list = self.list else { return }
            self.publishing = false
            let now = (bottom: self.positioned ? self.atBottom : true, unseen: self.unseen)
            self.published = now
            if list.bottom != now.bottom { list.bottom = now.bottom }
            if list.unseen != now.unseen { list.unseen = now.unseen }
        }
    }

    private func askForOlderIfNear() {
        guard positioned, !askedOlder, let list, case .top(.more)? = shownContent[Self.topID] else { return }
        let fromTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        guard fromTop < Self.olderReach else { return }
        askedOlder = true
        Task { @MainActor in list.loadOlder() }
    }

    @objc private func textSizeChanged() {
        collectionView.collectionViewLayout.invalidateLayout()
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: Scrolling

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard positioned else { return }
        // Only the reader's own scrolling decides whether the list keeps to the bottom.
        if scrollView.isDragging || scrollView.isDecelerating { stuck = atBottom }
        reportPosition()
        askForOlderIfNear()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // The reader took over from a scroll the list was animating.
        gliding = nil
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { stopped() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        stopped()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        let glide = gliding
        gliding = nil
        switch glide {
        case .toBottom:
            // Rows laid out on the way may have grown the list.
            if stuck { scrollToBottom(animated: false) }
        case .reveal:
            stuck = atBottom
        case nil:
            break
        }
        stopped()
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        stopped()
    }

    /// The list stopped: what came meanwhile goes in, once the scroll view has let go of the gesture.
    private func stopped() {
        Task { @MainActor [weak self] in
            guard let self, self.held else { return }
            self.update()
        }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        // The top row's spinner turns for as long as its view lives: off screen, the row lets it go.
        if cell is TopCell { cell.contentConfiguration = nil }
    }
}

/// The collection view, telling its controller after each layout pass (rows take their real height there).
private final class ListView: UICollectionView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

/// The top row's own cells.
private final class TopCell: UICollectionViewCell {}
