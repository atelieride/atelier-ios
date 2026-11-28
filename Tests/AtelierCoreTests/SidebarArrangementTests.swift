import Foundation
import Testing
@testable import AtelierCore

@Suite("The sidebar's arrangement on the device (protocol §6.5)")
struct SidebarArrangementTests {
    static let project = Project(id: "p1", name: "aurora-web", color: 1, open: true)

    static func claude(_ id: String, _ section: SessionSection, created: Double = 0, last: Double? = nil,
                       project: String = "p1") -> Session {
        let state: SessionState = switch section {
        case .needs: .waiting
        case .review: .done
        case .working: .running
        case .idle: .idle
        }
        return Session(id: id, project: project, title: id, claude: true, state: state, createdAt: created,
                       section: section, unread: section == .review, lastMessageAt: last)
    }

    static func terminal(_ id: String, created: Double = 0) -> Session {
        Session(id: id, project: "p1", title: id, claude: false, state: .running, createdAt: created, section: .idle)
    }

    static func resumable(_ id: String, ended: Double, project: String = "p1") -> Resumable {
        Resumable(id: id, project: project, title: id, endedAt: ended)
    }

    /// Every row first seen together at `at`.
    static func seen(_ sessions: [Session], at: Double = 1000) -> [String: SectionTracker.Entry] {
        var tracker = SectionTracker()
        tracker.update(sessions, now: at)
        return tracker.entries
    }

    static func arrange(_ layout: Layout?, _ sessions: [Session], _ resumables: [Resumable] = [],
                        entered: [String: SectionTracker.Entry]? = nil, features: HostFeatures? = nil) -> ProjectArrangement {
        SidebarArrangement.arrange(project: project, layout: layout, sessions: sessions, resumables: resumables,
                                   entered: entered ?? seen(sessions), features: features)
    }

    /// Each section as "kind: ids".
    static func outline(_ group: SidebarGroup) -> [String] {
        group.sections.map { "\($0.kind.rawValue): \($0.rows.map(\.id).joined(separator: " "))" }
    }

    // MARK: Without workspaces

    @Test("layout null: one group without a head, grouped by state, then Resume and Terminals")
    func nullLayout() throws {
        let sessions = [
            Self.terminal("z1", created: 5), Self.claude("idle1", .idle, created: 1),
            Self.claude("work1", .working, created: 2), Self.claude("need1", .needs, created: 3),
            Self.claude("rev1", .review, created: 4), Self.claude("other", .needs, project: "p2"),
        ]
        let arrangement = Self.arrange(nil, sessions, [Self.resumable("r1", ended: 10),
                                                       Self.resumable("r9", ended: 10, project: "p2")])
        #expect(!arrangement.hasWorkspaces)
        #expect(arrangement.groups.count == 1)
        let group = try #require(arrangement.groups.first)
        #expect(group.head == .plain)
        #expect(group.id == "p1")
        #expect(Self.outline(group) == [
            "needs: need1", "review: rev1", "working: work1", "idle: idle1", "resume: r1", "terminals: z1",
        ])
        #expect(!arrangement.isEmpty)
    }

    @Test("empty sections are left out; a project with no rows is empty")
    func empty() {
        let arrangement = Self.arrange(nil, [Self.claude("w", .working)])
        #expect(Self.outline(arrangement.groups[0]) == ["working: w"])
        let none = Self.arrange(Layout(), [])
        #expect(none.isEmpty)
        #expect(none.groups.count == 1)
        #expect(none.groups[0].sections.isEmpty)
    }

    @Test("without grouping by state: one Sessions section in manual order, pinned first")
    func manualOrder() {
        let sessions = [
            Self.claude("a", .needs, created: 1), Self.claude("b", .idle, created: 2),
            Self.claude("c", .working, created: 3), Self.claude("d", .review, created: 4),
            Self.claude("e", .idle, created: 0),
        ]
        let layout = Layout(groupByState: false, pins: ["d", "gone"], order: Layout.Order(sessions: ["c", "gone", "a"]))
        let group = Self.arrange(layout, sessions).groups[0]
        // Pinned (pin order), then the order listed, then the others oldest first.
        #expect(Self.outline(group) == ["sessions: d c a e b"])
        #expect(group.sections[0].rows.first == .session(sessions[3], pinned: true))
        #expect(group.sections[0].rows[1] == .session(sessions[2], pinned: false))
    }

    @Test("in a state section: pinned first, then the row that entered it last; rows first seen together by last message")
    func enteredOrder() {
        let a = Self.claude("a", .needs, created: 1, last: 300)
        let b = Self.claude("b", .needs, created: 2, last: 100)
        let c = Self.claude("c", .needs, created: 3, last: 200)
        let d = Self.claude("d", .needs, created: 4)
        var tracker = SectionTracker()
        tracker.update([a, b, c, d], now: 1000)
        #expect(Self.outline(Self.arrange(Layout(), [a, b, c, d], entered: tracker.entries).groups[0])
                == ["needs: a c b d"], "first seen together: newest last message first, none last")

        // b leaves Needs you and comes back later: it entered most recently.
        var away = b
        away.section = .working
        away.state = .running
        tracker.update([a, away, c, d], now: 2000)
        tracker.update([a, b, c, d], now: 3000)
        #expect(Self.outline(Self.arrange(Layout(), [a, b, c, d], entered: tracker.entries).groups[0])
                == ["needs: b a c d"])
        #expect(tracker.entries["a"]?.at == 1000, "staying in a section keeps when it entered")

        // A pin beats everything.
        #expect(Self.outline(Self.arrange(Layout(pins: ["d"]), [a, b, c, d], entered: tracker.entries).groups[0])
                == ["needs: d b a c"])
    }

    @Test("a row first seen after the others entered after them")
    func newcomer() {
        let a = Self.claude("a", .working, created: 1, last: 900)
        var tracker = SectionTracker()
        tracker.update([a], now: 1000)
        let late = Self.claude("late", .working, created: 2, last: 10)
        tracker.update([a, late], now: 1500)
        #expect(Self.outline(Self.arrange(Layout(), [a, late], entered: tracker.entries).groups[0])
                == ["working: late a"])
        // Rows that are gone are forgotten.
        tracker.update([late], now: 1600)
        #expect(tracker.entries["a"] == nil)
    }

    @Test("Idle: pinned rows, then the rows never placed by hand, then the placed ones in their order")
    func idleManual() {
        let sessions = [Self.claude("i1", .idle, created: 1), Self.claude("i2", .idle, created: 2),
                        Self.claude("i3", .idle, created: 3), Self.claude("i4", .idle, created: 0),
                        Self.claude("i5", .idle, created: 5)]
        let layout = Layout(pins: ["i2"], order: Layout.Order(sessions: ["i3", "gone", "i1"]))
        // Seen together, with no last message: the unplaced ones keep creation order.
        #expect(Self.outline(Self.arrange(layout, sessions).groups[0]) == ["idle: i2 i4 i5 i3 i1"])
    }

    @Test("Idle's rows never placed by hand: the latest to enter on top")
    func idleEntered() {
        let early = Self.claude("early", .idle, created: 1, last: 500)
        let placed = Self.claude("placed", .idle, created: 2)
        var tracker = SectionTracker()
        var late = Self.claude("late", .working, created: 3, last: 100)
        tracker.update([early, placed, late], now: 1000)
        late.section = .idle
        late.state = .idle
        tracker.update([early, placed, late], now: 2000)
        let layout = Layout(order: Layout.Order(sessions: ["placed"]))
        #expect(Self.outline(Self.arrange(layout, [early, placed, late], entered: tracker.entries).groups[0])
                == ["idle: late early placed"])
    }

    @Test("Sessions without grouping and Terminals keep the placed rows first, then the others oldest first")
    func manualPlacedFirst() {
        let sessions = [Self.claude("a", .idle, created: 3), Self.claude("b", .idle, created: 1),
                        Self.terminal("t1", created: 2), Self.terminal("t2", created: 0)]
        let layout = Layout(groupByState: false, order: Layout.Order(sessions: ["a"], terminals: ["t1"]))
        #expect(Self.outline(Self.arrange(layout, sessions).groups[0]) == ["sessions: a b", "terminals: t1 t2"])
    }

    @Test("Resume: pinned first, then newest first")
    func resumeOrder() {
        let resumables = [Self.resumable("r1", ended: 10), Self.resumable("r2", ended: 30),
                          Self.resumable("r3", ended: 20)]
        let group = Self.arrange(Layout(pins: ["r1"]), [], resumables).groups[0]
        #expect(Self.outline(group) == ["resume: r1 r2 r3"])
        #expect(group.sections[0].rows[0] == .resumable(resumables[0], pinned: true))
    }

    @Test("Terminals: manual order with pins, the others oldest first")
    func terminals() {
        let sessions = [Self.terminal("t1", created: 3), Self.terminal("t2", created: 1), Self.terminal("t3", created: 2),
                        Self.terminal("t4", created: 0)]
        let layout = Layout(pins: ["t4"], order: Layout.Order(sessions: ["t1"], terminals: ["t3"]))
        #expect(Self.outline(Self.arrange(layout, sessions).groups[0]) == ["terminals: t4 t3 t2 t1"])
    }

    // MARK: Workspaces

    static let places = [
        Layout.Place(id: "w1", name: "Main", color: 1, open: true),
        Layout.Place(id: "a1", name: "Review", color: 7, parent: "w2", open: true),
        Layout.Place(id: "w2", name: "Auth", color: 4, folder: "auth-fix", open: false),
        Layout.Place(id: "a2", name: "Spike", color: 3, parent: "w2", open: false),
        Layout.Place(id: "orphan", name: "Lost", color: 2, parent: "nowhere", open: true),
    ]

    static func workspaces(active: String = "w1", activities: Bool = true, members: [String: String]) -> Layout {
        Layout(workspaces: Layout.Workspaces(active: active, activities: activities, places: places, members: members))
    }

    @Test("one group per workspace in places order, its activities inside, rows by membership")
    func workspaceGroups() throws {
        let sessions = [
            Self.claude("s1", .working), Self.claude("s2", .needs), Self.claude("s3", .idle),
            Self.claude("s4", .review), Self.terminal("t1"),
        ]
        let layout = Self.workspaces(members: ["s1": "w2", "s2": "a1", "s3": "missing", "s4": "a2", "t1": "w2",
                                               "r1": "a1"])
        let arrangement = Self.arrange(layout, sessions, [Self.resumable("r1", ended: 5)])
        #expect(arrangement.hasWorkspaces)
        #expect(arrangement.groups.map(\.id) == ["w1", "w2"])
        let main = arrangement.groups[0]
        #expect(main.head == .workspace(Self.places[0]))
        #expect(main.isActive)
        #expect(main.startsOpen)
        #expect(Self.outline(main) == ["idle: s3"], "an unknown place: the place in front")
        #expect(main.activities.isEmpty)

        let auth = arrangement.groups[1]
        #expect(!auth.isActive)
        #expect(!auth.startsOpen)
        #expect(auth.activities.map(\.id) == ["a1", "a2"])
        #expect(auth.activities[0].head == .activity(Self.places[1]))
        #expect(Self.outline(auth.activities[0]) == ["needs: s2", "resume: r1"])
        #expect(Self.outline(auth.activities[1]) == ["review: s4"])
        #expect(!auth.activities[1].startsOpen)
        #expect(Self.outline(auth) == ["working: s1", "terminals: t1"])
        #expect(auth.rowCount == 5)
    }

    @Test("with activities off, an activity's rows are its workspace's")
    func activitiesOff() {
        let sessions = [Self.claude("s1", .working), Self.claude("s2", .needs)]
        let arrangement = Self.arrange(Self.workspaces(activities: false, members: ["s1": "a1", "s2": "w2"]), sessions)
        #expect(arrangement.groups[1].activities.isEmpty)
        #expect(Self.outline(arrangement.groups[1]) == ["needs: s2", "working: s1"])
    }

    @Test("an activity in front with activities off: its workspace is in front")
    func activeActivityOff() {
        let arrangement = Self.arrange(Self.workspaces(active: "a2", activities: false, members: [:]),
                                       [Self.claude("s1", .idle)])
        #expect(arrangement.groups.map(\.isActive) == [false, true])
        #expect(Self.outline(arrangement.groups[1]) == ["idle: s1"])
    }

    @Test("the activity in front is the active group; rows without a place go there")
    func activeActivity() {
        let arrangement = Self.arrange(Self.workspaces(active: "a1", members: [:]), [Self.claude("s1", .idle)])
        let auth = arrangement.groups[1]
        #expect(!auth.isActive)
        #expect(auth.containsActive)
        #expect(auth.activities[0].isActive)
        #expect(Self.outline(auth.activities[0]) == ["idle: s1"])
    }

    @Test("a place in front that doesn't exist: the first workspace")
    func unknownActive() {
        let arrangement = Self.arrange(Self.workspaces(active: "gone", members: ["s1": "gone"]), [Self.claude("s1", .idle)])
        #expect(arrangement.groups[0].isActive)
        #expect(Self.outline(arrangement.groups[0]) == ["idle: s1"])
    }

    @Test("an activity whose workspace is gone is left out; its rows go to the place in front")
    func orphanActivity() {
        let arrangement = Self.arrange(Self.workspaces(members: ["s1": "orphan"]), [Self.claude("s1", .idle)])
        #expect(!arrangement.groups.flatMap(\.activities).map(\.id).contains("orphan"))
        #expect(Self.outline(arrangement.groups[0]) == ["idle: s1"])
    }

    @Test("workspaces with no places at all: one group without a head")
    func noPlaces() {
        let layout = Layout(workspaces: Layout.Workspaces(active: "w1", activities: true, places: []))
        let arrangement = Self.arrange(layout, [Self.claude("s1", .idle)])
        #expect(!arrangement.hasWorkspaces)
        #expect(arrangement.groups.map(\.head) == [.plain])
    }

    // MARK: Dots

    @Test("a group's dot: waiting, else working, else done, else something to resume", arguments: [
        ([SessionSection.needs, .working, .review], "waiting 1"),
        ([.working, .working, .review], "working 2"),
        ([.review, .idle], "done 1"),
        ([.idle], "resume 1"),
    ])
    func dot(sections: [SessionSection], expected: String) {
        let sessions = sections.enumerated().map { Self.claude("s\($0.offset)", $0.element) }
        let group = Self.arrange(nil, sessions, [Self.resumable("r1", ended: 1)]).groups[0]
        #expect(group.dot.map { "\($0.kind.rawValue) \($0.count)" } == expected)
    }

    @Test("no dot with nothing going on; a workspace's dot counts its activities' rows")
    func treeDot() {
        #expect(Self.arrange(nil, [Self.claude("s", .idle)]).groups[0].dot == nil)
        let arrangement = Self.arrange(Self.workspaces(members: ["s1": "a1", "s2": "a2", "s3": "w2"]),
                                       [Self.claude("s1", .needs), Self.claude("s2", .needs), Self.claude("s3", .working)])
        #expect(arrangement.groups[1].dot == GroupDot(kind: .waiting, count: 2))
        #expect(arrangement.groups[1].activities[1].dot == GroupDot(kind: .waiting, count: 1))
        #expect(arrangement.groups[0].dot == nil)
    }

    @Test("plain terminals count in the dot by their section like any row")
    func terminalDot() {
        var busy = Self.terminal("t1")
        busy.section = .working
        #expect(Self.arrange(nil, [busy]).groups[0].dot == GroupDot(kind: .working, count: 1))
    }

    @Test("a folded project's dot: the most pressing of every group and activity in it")
    func projectDot() {
        #expect(Self.arrange(nil, [Self.claude("s", .idle)]).dot == nil)
        #expect(Self.arrange(nil, [Self.claude("s", .idle)], [Self.resumable("r1", ended: 1)]).dot
                == GroupDot(kind: .resume, count: 1))
        let arrangement = Self.arrange(Self.workspaces(members: ["s1": "a1", "s2": "w1", "s3": "w2", "s4": "a2"]),
                                       [Self.claude("s1", .needs), Self.claude("s2", .working),
                                        Self.claude("s3", .needs), Self.claude("s4", .review)])
        #expect(arrangement.dot == GroupDot(kind: .waiting, count: 2))
        let working = Self.arrange(Self.workspaces(members: ["s1": "a1", "s2": "w1"]),
                                   [Self.claude("s1", .working), Self.claude("s2", .working)])
        #expect(working.dot == GroupDot(kind: .working, count: 2))
    }

    // MARK: Closing a place

    @Test("a closing workspace's rows go to the one above, the first's to the one below; an activity's to its workspace")
    func closingTargets() {
        let layout = Self.workspaces(members: [:])
        #expect(layout.closing("w2") == PlaceClose(place: Self.places[2], target: Self.places[0], isActivity: false))
        #expect(layout.closing("w1") == PlaceClose(place: Self.places[0], target: Self.places[2], isActivity: false))
        #expect(layout.closing("a2") == PlaceClose(place: Self.places[3], target: Self.places[2], isActivity: true))
        #expect(layout.closing("missing") == nil)
        // A project's last workspace stays: there is nowhere for its rows to go.
        let one = Layout(workspaces: Layout.Workspaces(active: "w1", activities: true, places: [Self.places[0]]))
        #expect(one.closing("w1") == nil)
        #expect(Layout().closing("w1") == nil)
        // An activity Atelier doesn't show (activities off) isn't offered.
        #expect(Self.workspaces(activities: false, members: [:]).closing("a1") == nil)
    }

    @Test("busy, as a window's close asks about it: Claude working or waiting, a terminal running a command")
    func busy() {
        #expect(Self.claude("s1", .working).isBusy)
        #expect(Self.claude("s2", .needs).isBusy)
        #expect(!Self.claude("s3", .review).isBusy)
        #expect(!Self.claude("s4", .idle).isBusy)
        var failed = Self.claude("s5", .needs)
        failed.state = .error
        #expect(!failed.isBusy)
        #expect(Self.terminal("t1").isBusy)
        var shell = Self.terminal("t2")
        shell.state = .idle
        #expect(!shell.isBusy)
    }

    // MARK: Places to choose from

    @Test("the places to choose: each workspace, then its activities while Atelier shows them")
    func placeChoices() {
        let layout = Self.workspaces(members: [:])
        #expect(layout.placeChoices.map { "\($0.id)\($0.isActivity ? "*" : "")" } == ["w1", "w2", "a1*", "a2*"])
        #expect(Self.workspaces(activities: false, members: [:]).placeChoices.map(\.id) == ["w1", "w2"])
        #expect(Layout().placeChoices.isEmpty)
    }

    @Test("a row's place: its own when shown, its workspace while activities are hidden, else the one in front")
    func home() {
        let layout = Self.workspaces(active: "w2", members: ["s1": "a1", "s2": "missing", "s3": "w1"])
        #expect(layout.home(of: "s1") == "a1")
        #expect(layout.home(of: "s2") == "w2")
        #expect(layout.home(of: "new") == "w2")
        #expect(layout.home(of: "s3") == "w1")
        #expect(Self.workspaces(activities: false, members: ["s1": "a1"]).home(of: "s1") == "w2")
        #expect(Layout().home(of: "s1") == nil)
    }

    @Test("Atelier's default names: Workspace N counts the Workspace 1 that turning them on makes")
    func defaultNames() {
        #expect(NewPlace.workspaceName(after: nil) == "Workspace 2")
        #expect(NewPlace.workspaceName(after: Layout()) == "Workspace 2")
        #expect(NewPlace.workspaceName(after: Self.workspaces(members: [:])) == "Workspace 3")
        #expect(NewPlace.turnsWorkspacesOn(nil))
        #expect(NewPlace.turnsWorkspacesOn(Layout(workspaces: Layout.Workspaces(active: "", activities: true, places: []))))
        #expect(!NewPlace.turnsWorkspacesOn(Self.workspaces(members: [:])))
        #expect(NewPlace.activityName == "New activity")
    }

    @Test("New Workspace only where Atelier has workspaces on, New Activity only while it has activities on")
    func offers() {
        let off = Layout()
        let on = Self.workspaces(activities: true, members: [:])
        let parked = Self.workspaces(activities: false, members: [:])
        let none = HostFeatures(workspacesEverywhere: false, activities: false)
        let everywhere = HostFeatures(workspacesEverywhere: true, activities: false)
        let activities = HostFeatures(workspacesEverywhere: false, activities: true)
        #expect(!NewPlace.offersWorkspace(nil, features: none), "a project never shown: off")
        #expect(!NewPlace.offersWorkspace(off, features: none))
        #expect(NewPlace.offersWorkspace(on, features: none))
        #expect(NewPlace.offersWorkspace(nil, features: everywhere))
        #expect(NewPlace.offersWorkspace(off, features: everywhere), "in every project, its window closed since")
        // An older computer sends no switches: the layout says.
        #expect(!NewPlace.offersWorkspace(off, features: nil))
        #expect(NewPlace.offersWorkspace(on, features: nil))
        // Activities: the switch, over a layout that may be older; never without a workspace.
        #expect(!NewPlace.offersActivity(on, features: none))
        #expect(NewPlace.offersActivity(parked, features: activities))
        #expect(!NewPlace.offersActivity(off, features: HostFeatures(workspacesEverywhere: true, activities: true)))
        #expect(NewPlace.offersActivity(on, features: nil))
        #expect(!NewPlace.offersActivity(parked, features: nil))
    }

    @Test("activities show as Atelier's switch says, over a layout kept from before it changed")
    func activitiesFollowTheSwitch() {
        let sessions = [Self.claude("s1", .working)]
        let layout = Self.workspaces(activities: true, members: ["s1": "a1"])
        let off = Self.arrange(layout, sessions, features: HostFeatures(workspacesEverywhere: false, activities: false))
        #expect(off.groups[1].activities.isEmpty)
        #expect(Self.outline(off.groups[1]) == ["working: s1"])
        let on = Self.arrange(Self.workspaces(activities: false, members: ["s1": "a1"]), sessions,
                              features: HostFeatures(workspacesEverywhere: false, activities: true))
        #expect(on.groups[1].activities.map(\.id) == ["a1", "a2"])
        #expect(Self.arrange(layout, sessions).groups[1].activities.map(\.id) == ["a1", "a2"], "no switches: the layout says")
    }

    @Test("a new place's color, by Atelier's rules: one nobody wears, never its workspace's own")
    func newPlaceColors() {
        // Off: after Workspace 1's color.
        #expect(NewPlace.workspaceColor(after: nil) == 2)
        // Places wear 1, 7, 4, 3, 2: the first free one.
        #expect(NewPlace.workspaceColor(after: Self.workspaces(members: [:])) == 5)
        // Every color worn by some place: one no workspace wears.
        // Eight worn: the ninth, nobody's yet.
        let eight = (1...8).map { Layout.Place(id: "p\($0)", name: "", color: $0, parent: $0 <= 2 ? nil : "p1") }
        #expect(NewPlace.workspaceColor(eight) == 9)
        #expect(NewPlace.activityColor(in: eight[0], places: eight) == 9)
        let full = (1...12).map { Layout.Place(id: "p\($0)", name: "", color: $0, parent: $0 <= 2 ? nil : "p1") }
        #expect(NewPlace.workspaceColor(full) == 3)
        // An activity's search starts after its workspace's color (4 for Auth): 5 is free.
        let places = Self.places
        #expect(NewPlace.activityColor(in: places[2], places: places) == 5)
        // Nothing free: not its workspace's, not a sibling's, not another workspace's.
        let busy = full + [Layout.Place(id: "a9", name: "", color: 4, parent: "p2")]
        let color = NewPlace.activityColor(in: full[1], places: busy)
        #expect(![1, 2, 4].contains(color))
    }

    @Test("an empty project is listed apart unless someone made places in it")
    func bare() {
        #expect(Self.arrange(nil, []).isBare)
        let one = Layout(workspaces: Layout.Workspaces(active: "w1", activities: true, places: [Self.places[0]]))
        #expect(Self.arrange(one, []).isBare)
        #expect(!Self.arrange(Self.workspaces(members: [:]), []).isBare)
        let withActivity = Layout(workspaces: Layout.Workspaces(
            active: "w1", activities: true,
            places: [Self.places[0], Layout.Place(id: "a9", name: "Spike", color: 3, parent: "w1")]))
        #expect(!Self.arrange(withActivity, []).isBare)
        #expect(!Self.arrange(nil, [Self.claude("s1", .idle)]).isBare)
    }
}
