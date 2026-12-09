import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Atelier
@testable import AtelierCore

@MainActor
// One at a time: each test turns accessibility automation on for the whole process, and off again.
@Suite("The dialog card as VoiceOver reads it, hosted in a window of the test app", .serialized)
struct DialogCardAccessibilityTests {
    /// Counts the times the card asked for the terminal.
    final class Opened {
        var count = 0
    }

    /// The accessibility element named `id` under `root`, walked as an assistive technology walks them: a container's
    /// elements, else a view's subviews.
    static func element(_ id: String, in root: NSObject) -> NSObject? {
        if identifier(of: root) == id { return root }
        var children: [NSObject] = []
        let count = root.accessibilityElementCount()
        if count != NSNotFound, count > 0 {
            children = (0..<count).compactMap { root.accessibilityElement(at: $0) as? NSObject }
        } else if let elements = root.accessibilityElements as? [NSObject] {
            children = elements
        }
        if let view = root as? UIView { children += view.subviews }
        for child in children {
            if let found = element(id, in: child) { return found }
        }
        return nil
    }

    /// Turns accessibility automation on or off in this process and returns what it was. SwiftUI builds its
    /// accessibility elements only once an assistive technology or a UI test asks for them; this is the switch UI
    /// tests run with (`_AXSSetAutomationEnabled`, in the simulator's libAccessibility, as snapshot libraries use it).
    @discardableResult
    static func automation(_ on: Bool) -> Bool {
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let get = dlsym(library, "_AXSAutomationEnabled"), let set = dlsym(library, "_AXSSetAutomationEnabled")
        else { return false }
        let was = unsafeBitCast(get, to: (@convention(c) () -> Bool).self)()
        unsafeBitCast(set, to: (@convention(c) (Bool) -> Void).self)(on)
        return was
    }

    /// Its accessibility identifier: SwiftUI's elements answer it without declaring `UIAccessibilityIdentification`.
    static func identifier(of object: NSObject) -> String? {
        let getter = #selector(getter: UIAccessibilityIdentification.accessibilityIdentifier)
        guard object.responds(to: getter) else { return nil }
        return object.perform(getter)?.takeUnretainedValue() as? String
    }

    /// The permission card on screen, its terminal counted.
    static func host(_ opened: Opened) async throws -> (UIWindow, SessionDialogTests.Shown) {
        let shown = try await SessionDialogTests.card()
        let card = DialogCard(content: CardContent.make(SessionDialogTests.bash, entry: nil),
                              screen: SessionDialogTests.bash, dialog: shown.stream.dialog,
                              openTerminal: { opened.count += 1 })
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: card)
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(300))
        return (window, shown)
    }

    /// `card` in a window of the test app.
    static func show(_ card: some View) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: card)
        window.makeKeyAndVisible()
        return window
    }

    static func notEnabled(_ id: String, in window: UIWindow) -> Bool? {
        element(id, in: window).map { $0.accessibilityTraits.contains(.notEnabled) }
    }

    /// The page just answered takes no tap while the next one is read: VoiceOver says its options are dimmed too.
    @Test("the page just answered reads its options as not enabled, in both styles", arguments: [false, true])
    func anAnsweredPageIsNotEnabled(terminalStyle: Bool) async throws {
        let was = Self.automation(true)
        defer { Self.automation(was) }
        let shown = try await SessionDialogTests.card()
        let dialog = shown.stream.dialog
        let content = CardContent.make(SessionDialogTests.bash, entry: nil)
        let window = try Self.show(Group {
            if terminalStyle {
                TerminalDialogCard(content: content, screen: SessionDialogTests.bash, dialog: dialog, openTerminal: {})
            } else {
                DialogCard(content: content, screen: SessionDialogTests.bash, dialog: dialog, openTerminal: {})
            }
        })
        defer { window.isHidden = true }
        #expect(await eventually { Self.notEnabled("dialog-option-1", in: window) == false })
        #expect(Self.notEnabled("dialog-amend", in: window) == false)

        dialog.choose(SessionDialogTests.bash.options[0])
        let choice = try await SessionDialogTests.choice(1, on: shown.link)
        shown.link.host(.ok(rid: choice.rid))
        #expect(await eventually { dialog.isAnswered })
        #expect(await eventually { Self.notEnabled("dialog-option-1", in: window) == true })
        #expect(Self.notEnabled("dialog-option-4", in: window) == true)
        #expect(Self.notEnabled("dialog-amend", in: window) == true)
        if terminalStyle { #expect(Self.notEnabled("dialog-escape", in: window) == true) }
    }

    /// The card's own way to the terminal sits on its title row, the element VoiceOver lands on first: on the card's
    /// container (not an element) VoiceOver would never offer it.
    @Test("the title row offers Open the terminal, and it opens it")
    func theTitleRowOpensTheTerminal() async throws {
        let was = Self.automation(true)
        defer { Self.automation(was) }
        let opened = Opened()
        let (window, shown) = try await Self.host(opened)
        defer { window.isHidden = true }
        // The card is read at all: its options are there.
        #expect(Self.element("dialog-option-1", in: window) != nil)
        let title = try #require(Self.element("dialog-card", in: window))
        let actions = title.accessibilityCustomActions ?? []
        let open = try #require(actions.first { $0.name == "Open the terminal" }, "actions: \(actions.map(\.name))")
        // SwiftUI's actions come with a handler or with a target and a selector.
        if let handler = open.actionHandler {
            #expect(handler(open))
        } else {
            _ = (open.target as? NSObject)?.perform(open.selector, with: open)
        }
        #expect(opened.count == 1)
        _ = shown
    }

    /// The texts shown in selectable text views under `view`.
    static func selectable(in view: UIView) -> [String] {
        ((view as? SelectableTextView).map { [$0.text ?? ""] } ?? []) + view.subviews.flatMap { selectable(in: $0) }
    }

    /// A permission for a tool that is neither a command nor an edit: the card shows the tool and what it is called on.
    @Test("a tool's request selects on both cards: the Conversation card's box, the Terminal card's rows one by one")
    func aToolsRequestSelects() async throws {
        let shown = try await SessionDialogTests.card()
        let page = "https://example.org/docs/a-page"
        let screen = DialogScreen(id: "t1", ask: "a1.Pg3x_9Qz", kind: .permission,
                                  rows: ["Fetch", page, "Do you want to proceed?"],
                                  options: SessionDialogTests.bash.options, entry: 5)
        let entry = Entry(n: 5, .tool(ToolCall(tool: "WebFetch", target: page, status: .running)))
        let content = CardContent.make(screen, entry: entry)
        for terminalStyle in [false, true] {
            let window = try Self.show(Group {
                if terminalStyle {
                    TerminalDialogCard(content: content, screen: screen, dialog: shown.stream.dialog, openTerminal: {})
                } else {
                    DialogCard(content: content, screen: screen, dialog: shown.stream.dialog, openTerminal: {})
                }
            })
            defer { window.isHidden = true }
            let wanted = terminalStyle ? [page, "Do you want to proceed?"] : ["WebFetch \(page)"]
            #expect(await eventually { wanted.allSatisfy(Self.selectable(in: window).contains) },
                    "terminal style \(terminalStyle): \(Self.selectable(in: window))")
        }
    }
}
