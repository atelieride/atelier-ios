import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Text whose words select with the system's handles, as in Notes: a read-only TextKit 2 text view, as tall as its
/// text for the width offered (`wraps: false`: on one line per paragraph, as wide as its widest line). It takes the
/// whole width offered, or with `hugs` only as much as its widest line, as a SwiftUI text does. Accessibility reads it
/// as one static text, `label`, made on the SwiftUI side: the UIKit views inside are hidden from it, so a container
/// that ignores its children (a reply read as one) still answers for every point of it. Links open as SwiftUI's do,
/// through the environment's `openURL`; the edit menu adds Copy Message when the environment has the message's text
/// (`messageText`).
///
/// With `drawnUntilHeld`, a text that wraps is drawn by a light view (`TextDrawing`) and becomes a text view only when
/// a hold begins on it, the word under the finger selected and the edit menu up; a tap on a link opens it. A text view
/// costs much more to make and lay out, and every one alive slows the others' layout: this is for texts that come many
/// at once, a table's cells. The drag that extends a selection while the first finger is still down is the one thing
/// such a text doesn't do.
struct SelectableText: View {
    let text: NSAttributedString
    let wraps: Bool
    let hugs: Bool
    let drawnUntilHeld: Bool
    let label: String

    init(_ text: NSAttributedString, wraps: Bool = true, hugs: Bool = false, drawnUntilHeld: Bool = false,
         label: String) {
        self.text = text
        self.wraps = wraps
        self.hugs = hugs
        self.drawnUntilHeld = drawnUntilHeld && wraps
        self.label = label
    }

    var body: some View {
        SelectableTextHost(text: text, wraps: wraps, hugs: hugs, drawnUntilHeld: drawnUntilHeld)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityAddTraits(.isStaticText)
    }

    /// Its first line's baseline as SwiftUI text's, for a stack aligned on `.firstTextBaseline` (a SwiftUI view
    /// around a UIKit one has no baseline of its own).
    func alignedOnFirstBaseline() -> some View {
        modifier(FirstBaseline(text: text, wraps: wraps))
    }
}

extension EnvironmentValues {
    /// The whole message a selectable text belongs to, which its edit menu's Copy Message copies: a reply's Markdown
    /// as it came, a prompt's or an answer's text as typed. Without one the menu has no Copy Message.
    @Entry var messageText: String? = nil
}

/// The text view inside `SelectableText`, sized by `TextMeasure`.
struct SelectableTextHost: UIViewRepresentable {
    let text: NSAttributedString
    let wraps: Bool
    let hugs: Bool
    var drawnUntilHeld = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SelectableTextBox {
        SelectableTextBox(delegate: context.coordinator, drawnUntilHeld: drawnUntilHeld)
    }

    func updateUIView(_ box: SelectableTextBox, context: Context) {
        #if DEBUG
        // With `-FakeOpenURL YES`, links open into the app's stand-in, never the browser: a UI test stays in the app.
        context.coordinator.openURL = OpenedLinks.standsIn ? OpenedLinks.action : context.environment.openURL
        #else
        context.coordinator.openURL = context.environment.openURL
        #endif
        context.coordinator.messageText = context.environment.messageText
        box.show(text, wraps: wraps, tint: UIColor(Aurora.brand))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SelectableTextBox, context: Context) -> CGSize? {
        let width = wraps ? proposal.width.flatMap { $0.isFinite ? $0 : nil } : nil
        let measured = TextMeasure.measure(text, width: width, scale: context.environment.displayScale)
        // Hugging or offered no width, it reports its widest line as a SwiftUI text does, even when that is a little
        // more than the width offered. Its sizes are on the pixel as SwiftUI puts a text's (`TextMeasure`), which
        // SwiftUI takes as they are.
        let fitted = width.map { hugs ? measured.lineWidth : $0 } ?? measured.lineWidth
        return CGSize(width: fitted, height: measured.size.height)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, @preconcurrency UIEditMenuInteractionDelegate {
        var openURL: OpenURLAction?
        var messageText: String?

        /// A link tapped in a text drawn until held: opened as a text view's is.
        func open(_ url: URL) {
            openURL?(url)
        }

        /// A tap on a link opens it as SwiftUI text does. An image in the text (a task's box, a prompt's photo
        /// marker) is words, not a picture to act on: a tap on it does nothing. Any other item keeps UIKit's action.
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem,
                      defaultAction: UIAction) -> UIAction? {
            switch textItem.content {
            case .link(let url):
                guard let openURL else { return defaultAction }
                return UIAction { _ in openURL(url) }
            case .textAttachment:
                return nil
            default:
                return defaultAction
            }
        }

        /// Holding an image in the text opens no menu of its own (an image's Copy Image and Save to Camera Roll, which
        /// would put a picture on the pasteboard or ask for the photo library). UIKit keeps such a hold for the image
        /// even so: the hold selects the image here, with the text's own menu, as a hold on words does
        /// (`SelectableTextView.selectHeld`). A link keeps the system's menu and preview.
        func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem,
                      defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
            guard case .textAttachment = textItem.content else {
                return UITextItem.MenuConfiguration(preview: .default, menu: defaultMenu)
            }
            let held = textItem.range
            // Once UIKit is done with the hold it gave the image.
            Task { @MainActor [weak textView] in (textView as? SelectableTextView)?.selectHeld(held) }
            return nil
        }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            Self.editMenu(suggestedActions, message: messageText)
        }

        /// The edit menu over a held image's selection (`SelectableTextView.selectHeld`): the same actions as the
        /// text's own menu.
        func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                 suggestedActions: [UIMenuElement]) -> UIMenu? {
            Self.editMenu(suggestedActions, message: messageText)
        }

        /// The system's actions for a selection, with Copy Message right after Copy when the text belongs to a
        /// message (`message`): in the system's edit group, on the menu's first page. Without that group or its
        /// Copy, Copy Message comes last.
        static func editMenu(_ suggested: [UIMenuElement], message: String?) -> UIMenu {
            guard let message else { return UIMenu(children: suggested) }
            let copyMessage = UIAction(title: "Copy Message", image: UIImage(systemName: "text.bubble")) { _ in
                Pasteboard.copy(message)
            }
            var actions = suggested
            let copy = #selector(UIResponderStandardEditActions.copy(_:))
            if let index = actions.firstIndex(where: { ($0 as? UIMenu)?.identifier == .standardEdit }),
               let edit = actions[index] as? UIMenu,
               let after = edit.children.firstIndex(where: { ($0 as? UICommand)?.action == copy }) {
                var children = edit.children
                children.insert(copyMessage, at: after + 1)
                actions[index] = edit.replacingChildren(children)
            } else {
                actions.append(copyMessage)
            }
            return UIMenu(children: actions)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            (textView as? SelectableTextView)?.selectionDidChange()
        }
    }
}

/// A text's first baseline as SwiftUI gives a `Text`'s: on the nearest pixel.
private struct FirstBaseline: ViewModifier {
    let text: NSAttributedString
    let wraps: Bool
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        // SwiftUI asks for the guide on the main thread, while it lays out; the text is never changed.
        nonisolated(unsafe) let text = text
        let wraps = wraps
        let scale = max(displayScale, 1)
        return content.alignmentGuide(.firstTextBaseline) { dimensions in
            let width = wraps ? dimensions.width : nil
            let baseline = MainActor.assumeIsolated { TextMeasure.firstBaseline(of: text, width: width) }
            // On the pixel as SwiftUI puts a text's guide (`TextMeasure.onPixels`): the same value as the guide of a
            // SwiftUI text beside it, to the last bit, so the stack around them is never a pixel taller.
            return TextMeasure.onPixels((baseline * scale).rounded(), scale: scale)
        }
    }
}

/// The view around a selectable text view, hidden from accessibility with it: `SelectableText` is the element. A text
/// drawn until held has a `TextDrawing` here instead, and gets its text view when a hold begins on it.
final class SelectableTextBox: UIView {
    /// The text view: from the start, or once a hold began on the text drawn until then.
    private(set) var textView: SelectableTextView?
    /// The text drawn until a hold begins on it; gone once the text view takes its place.
    private(set) var drawing: TextDrawing?
    /// The text view's delegate, kept for a text view made later.
    private weak var delegate: SelectableTextHost.Coordinator?
    private var text: NSAttributedString?
    private var wraps = true
    private var tint: UIColor?

    init(delegate: SelectableTextHost.Coordinator?, drawnUntilHeld: Bool = false) {
        self.delegate = delegate
        super.init(frame: .zero)
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        if drawnUntilHeld {
            let drawing = TextDrawing()
            addSubview(drawing)
            self.drawing = drawing
            addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(held(_:))))
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        } else {
            let textView = SelectableTextView()
            textView.delegate = delegate
            addSubview(textView)
            self.textView = textView
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows `text`, its lines wrapping at the box's width or not, the selection tinted `tint`.
    func show(_ text: NSAttributedString, wraps: Bool, tint: UIColor) {
        self.text = text
        self.wraps = wraps
        self.tint = tint
        if let textView {
            textView.wraps = wraps
            textView.show(text)
            textView.tintColor = tint
        }
        drawing?.show(text)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        textView?.frame = bounds
        drawing?.frame = bounds
    }

    /// A hold on the drawn text: a text view takes its place with the word under the finger selected, and the edit
    /// menu comes up as the finger lifts, as a text view's own hold does. The box's gestures go once the hold is over.
    @objc private func held(_ hold: UILongPressGestureRecognizer) {
        switch hold.state {
        case .began:
            let textView = textView ?? takeOver(keepingGestures: true)
            textView.selectWord(at: hold.location(in: textView))
        case .ended:
            if let textView, textView.selectedRange.length > 0 { textView.showHeldMenu(textView.selectedRange) }
            dropGestures()
        case .cancelled, .failed:
            if textView != nil { dropGestures() }
        default:
            break
        }
    }

    /// A tap on the drawn text opens the link under it, as a text view's tap does; anywhere else it does nothing.
    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard let drawing, let url = drawing.link(at: tap.location(in: drawing)) else { return }
        delegate?.open(url)
    }

    /// A text view in the drawing's place, showing the same text, laid out at once. The box's own gestures go: from
    /// now on the text view's take every touch, as in a text that was never drawn. A hold that brings the text view
    /// keeps them until it ends: removing its own recognizer would cut it short, and the menu with it.
    @discardableResult
    func takeOver(keepingGestures: Bool = false) -> SelectableTextView {
        if let textView { return textView }
        let textView = SelectableTextView()
        textView.delegate = delegate
        textView.frame = bounds
        if let text {
            textView.wraps = wraps
            textView.show(text)
        }
        textView.tintColor = tint
        addSubview(textView)
        textView.layoutIfNeeded()
        self.textView = textView
        drawing?.removeFromSuperview()
        drawing = nil
        if !keepingGestures { dropGestures() }
        return textView
    }

    private func dropGestures() {
        gestureRecognizers?.forEach(removeGestureRecognizer)
    }
}

/// A read-only, selectable TextKit 2 text view that never scrolls: no insets or line padding, a clear background,
/// links in the text's own colours, the selection tinted by `tintColor`. Its marked paragraphs (washes, rules) and
/// pixel blocks draw through `MarkedLayout`, its inline code's boxes beneath the selection (`MarkedUnderlay`). Copy
/// puts plain text; `TextSelection` hears when its selection begins and ends.
final class SelectableTextView: UITextView {
    // Its own TextKit 2 stack, kept here (the text view holds it only through its container). Never UITextView's
    // `layoutManager`: asking for it turns the view to TextKit 1.
    private let storage = NSTextContentStorage()
    private let layout = NSTextLayoutManager()
    private let marks = MarkedLayout()
    private let underlay = MarkedUnderlay()
    /// What the underlay's boxes were made for: the text shown, its width and the display's scale.
    private var underlayMadeFor: (text: NSAttributedString, size: CGSize, scale: CGFloat)?
    /// The text to show, and the text shown: that text as laid out for the view's width (`TextMeasure`), set again
    /// only when it changes, so a redraw keeps the selection.
    private var source: NSAttributedString?
    private var shown: NSAttributedString?

    /// Whether lines wrap at the view's width; when they don't, the text is laid out on an unbounded width, or on the
    /// view's own (its widest line's) when a paragraph is centred or aligned right (`fitUnwrapped`).
    var wraps = true {
        didSet {
            guard wraps != oldValue else { return }
            textContainer.widthTracksTextView = wraps
            fitUnwrapped()
        }
    }
    /// Whether a paragraph of the text shown is centred or aligned right (the leading edge of a right-to-left layout).
    private var aligned = false

    init() {
        let container = NSTextContainer(size: .zero)
        container.lineFragmentPadding = 0
        layout.textContainer = container
        storage.addTextLayoutManager(layout)
        super.init(frame: .zero, textContainer: container)
        layout.delegate = marks
        insertSubview(underlay, at: 0)
        addGestureRecognizer(touches)
        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        // The status bar's tap scrolls the list only while no other scroll view on screen may take it.
        scrollsToTop = false
        textContainerInset = .zero
        // Text, not a scroll view: no insets for the bars it passes under, and none of a scroll view's edge effects
        // (they blur and dim the text there, over the list's own).
        contentInsetAdjustmentBehavior = .never
        if #available(iOS 26, *) {
            for edge in [topEdgeEffect, bottomEdgeEffect, leftEdgeEffect, rightEdgeEffect] { edge.isHidden = true }
        }
        backgroundColor = .clear
        // Links keep the colour the text gives them.
        linkTextAttributes = [:]
        // Inline code's box reaches a point past the last line.
        clipsToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows `text`, unless it is the text shown already.
    func show(_ text: NSAttributedString) {
        if let source, source === text || source.isEqual(to: text) { return }
        source = text
        setNeedsLayout()
        if bounds.width > 0 { showLaidOut() }
    }

    override func layoutSubviews() {
        showLaidOut()
        super.layoutSubviews()
        // At the back, beneath the view UIKit draws the selection's highlight in.
        if subviews.first !== underlay { sendSubviewToBack(underlay) }
        underlay.frame = CGRect(origin: .zero, size: bounds.size)
        let scale = max(traitCollection.displayScale, 1)
        guard let shown else { return }
        if let made = underlayMadeFor, made.text === shown, made.size == bounds.size, made.scale == scale { return }
        underlay.update(from: layout, scale: scale)
        underlayMadeFor = (shown, bounds.size, scale)
    }

    /// Copy puts the selected words as plain text (`Pasteboard.plainText`), never the styled text: a command pastes
    /// as it reads, and words pasted into a document take its style rather than the app's fonts and colours.
    override func copy(_ sender: Any?) {
        let range = selectedRange
        guard range.length > 0, let text = attributedText else { return }
        Pasteboard.copy(Pasteboard.plainText(of: text, in: range))
    }

    /// Select All too, while the selection isn't the whole text: UIKit offers it only in text that can be edited.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(selectAll(_:)) { return selectedRange.length < attributedText.length }
        return super.canPerformAction(action, withSender: sender)
    }

    /// A plain tap on the text doesn't take the focus: the keyboard stays with the composer. Anything else does, and
    /// taking it begins a selection: `TextSelection` hears of it before the focus moves, so a selection taken over from
    /// another text view is never without one. (A hold sends the keyboard away earlier still, before UIKit gives the
    /// text the focus: the list around begins the selection then, from `isPressedToSelect`.) Refused the focus, the
    /// view that kept it keeps its selection.
    override func becomeFirstResponder() -> Bool {
        if isFirstResponder { return super.becomeFirstResponder() }
        guard Self.takesFocus(gesturesUnderWay: gesturesUnderWay) else { return false }
        let before = TextSelection.shared.active
        TextSelection.shared.began(self)
        let became = super.becomeFirstResponder()
        if !became {
            TextSelection.shared.ended(self)
            if let before, before.isFirstResponder { TextSelection.shared.began(before) }
        }
        return became
    }

    /// Whether the text view takes the focus while `gestures` are under way: unless they are all single taps. Any
    /// other gesture (a hold, a double tap, a handle's drag, one UIKit selects through that this doesn't know) or none
    /// at all takes it, so selecting never stops working; at worst a tap closes the keyboard.
    static func takesFocus(gesturesUnderWay gestures: [UIGestureRecognizer]) -> Bool {
        gestures.isEmpty || !gestures.allSatisfy { ($0 as? UITapGestureRecognizer)?.numberOfTapsRequired == 1 }
    }

    /// Pressed to select: a gesture of its own under way that takes the focus (a hold, a double tap), the focus not
    /// taken yet.
    var isPressedToSelect: Bool {
        let gestures = gesturesUnderWay
        return !isFirstResponder && !gestures.isEmpty && Self.takesFocus(gesturesUnderWay: gestures)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        // Not the first responder (any more): its selection goes, so it never comes back with the view (its row
        // scrolled away and back, the focus back in it). A refused resign keeps it.
        if !isFirstResponder {
            if selectedRange.length > 0 { selectedRange = NSRange(location: selectedRange.location, length: 0) }
            TextSelection.shared.ended(self)
        }
        return resigned
    }

    /// Gone from the window (its row rebuilt): the selection it held ends, the focus or not. `TextSelection` holds it
    /// weakly and would otherwise lose it without a word, leaving the list around held.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { TextSelection.shared.ended(self) }
    }

    /// Its gestures under way or just recognised.
    private var gesturesUnderWay: [UIGestureRecognizer] {
        (gestureRecognizers ?? []).filter { [.began, .changed, .ended].contains($0.state) }
    }

    /// Selects `range` as a hold there would and shows the edit menu over it once the finger lifts: for an image in
    /// the text (a task's box), whose hold UIKit keeps for the image's own menu rather than for selecting.
    func selectHeld(_ range: NSRange) {
        guard range.location != NSNotFound, NSMaxRange(range) <= attributedText.length,
              isFirstResponder || becomeFirstResponder() else { return }
        selectedRange = range
        selectionDidChange()
        // A menu shown while the finger is still down goes when it lifts, as UIKit ends the hold.
        if touches.touching {
            touches.onLift = { [weak self] in self?.showHeldMenu(range) }
        } else {
            showHeldMenu(range)
        }
    }

    /// The edit menu over `range`, when it is still the selection: the text's actions, from a menu interaction of
    /// this view's whose delegate is the text's (UIKit shows the text view's own only after its own gestures). Also
    /// what a hold on a text drawn until then shows as the finger lifts (`SelectableTextBox`): that hold was the
    /// drawing's, not this view's.
    func showHeldMenu(_ range: NSRange) {
        guard isFirstResponder, selectedRange == range, let selected = selectedTextRange else { return }
        let rect = firstRect(for: selected)
        let menu = heldMenu ?? {
            let menu = UIEditMenuInteraction(delegate: delegate as? UIEditMenuInteractionDelegate)
            addInteraction(menu)
            heldMenu = menu
            return menu
        }()
        menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil,
                                                           sourcePoint: CGPoint(x: rect.midX, y: rect.minY)))
    }

    /// The menu a held image's or a drawn text's selection shows (`showHeldMenu`), made on first use.
    private var heldMenu: UIEditMenuInteraction?
    /// The fingers on the text, followed without ever taking a gesture from UIKit's.
    private let touches = TouchWatch()

    /// Tells `TextSelection` whether this view holds a selection now: words selected with the focus, as the reader
    /// selects them. Words UIKit marks without it (a link's, under its menu) aren't one: the marking goes later
    /// without a word, and the list would stay held for nothing.
    func selectionDidChange() {
        if selectedRange.length > 0, isFirstResponder {
            TextSelection.shared.began(self)
        } else {
            TextSelection.shared.ended(self)
        }
    }

    /// Selects the word at `point` (in this view's coordinates), taking the focus, as its own hold does: what a hold
    /// on a text drawn until then does once this view takes its place (`SelectableTextBox`). Where no word is (a dash,
    /// a symbol), the character under the finger, as a whole (an emoji with its modifiers). Over nothing to select
    /// (spaces) it leaves the focus where it is: taking it would close the keyboard and hold the list for nothing.
    func selectWord(at point: CGPoint) {
        guard let range = heldRange(at: point), becomeFirstResponder() else { return }
        selectedTextRange = range
        selectionDidChange()
    }

    /// What a hold at `point` selects: the word there, or else the character under the finger; nil over spaces.
    private func heldRange(at point: CGPoint) -> UITextRange? {
        guard let near = closestPosition(to: point) else { return nil }
        if let word = tokenizer.rangeEnclosingPosition(near, with: .word, inDirection: .storage(.forward))
            ?? tokenizer.rangeEnclosingPosition(near, with: .word, inDirection: .storage(.backward)) {
            return word
        }
        let text = attributedText.string as NSString
        guard let under = characterRange(at: point), text.length > 0 else { return nil }
        let at = min(max(offset(from: beginningOfDocument, to: under.start), 0), text.length - 1)
        let character = text.rangeOfComposedCharacterSequence(at: at)
        guard !text.substring(with: character).allSatisfy(\.isWhitespace),
              let start = position(from: beginningOfDocument, offset: character.location),
              let end = position(from: start, offset: character.length) else { return nil }
        return textRange(from: start, to: end)
    }

    /// The text as measured for this width, its paragraphs where the measure put them.
    private func showLaidOut() {
        guard let source else { return }
        let width = wraps ? bounds.width : nil
        let text = TextMeasure.measure(source, width: width, scale: traitCollection.displayScale).text
        fitUnwrapped()
        if let shown, shown === text || shown.isEqual(to: text) { return }
        shown = text
        aligned = TextMeasure.hasAlignedParagraph(text)
        fitUnwrapped()
        attributedText = text
        setNeedsLayout()
    }

    /// A text that never wraps lays out on an unbounded width, where a centred or right-aligned line would stand out of
    /// sight: such a text lays out on the view's own width, its widest line's, as a SwiftUI text aligns its lines
    /// within its own frame.
    private func fitUnwrapped() {
        guard !wraps else { return }
        let width = aligned ? bounds.width : CGFloat.greatestFiniteMagnitude
        if textContainer.size.width != width { textContainer.size = CGSize(width: width, height: 0) }
    }
}

/// Follows the fingers on a view without ever recognising a gesture, preventing one or being prevented by one: says
/// when the last finger lifts, which UIKit tells no view whose touches a gesture took.
private final class TouchWatch: UIGestureRecognizer {
    /// Called once, when the fingers down now have all lifted.
    var onLift: (() -> Void)?
    /// Whether a finger is on the view.
    private(set) var touching = false

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        touching = true
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        lifted(touches, event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        lifted(touches, event)
    }

    private func lifted(_ ended: Set<UITouch>, _ event: UIEvent) {
        let down = (event.touches(for: self) ?? []).filter { !ended.contains($0) && $0.phase != .ended
            && $0.phase != .cancelled }
        guard down.isEmpty else { return }
        touching = false
        let lift = onLift
        onLift = nil
        lift?()
        state = .failed
    }

    override func reset() {
        super.reset()
        touching = false
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// Styled text as `SelectableTextView` lays it out, on a TextKit 2 stack of its own: its size and first baseline for
/// a width, and the text laid out there, whose pixel blocks (`atelierPixelBlock`) are each rounded up to the pixel.
/// Kept by text, width and scale.
@MainActor
enum TextMeasure {
    struct Measured {
        /// Its width (the widest line when measured without a width) and height, rounded up to the pixel as a SwiftUI
        /// text's.
        let size: CGSize
        /// Its widest line, rounded up to the pixel: how wide a SwiftUI text is, which can be a little wider than the
        /// width it was measured for (the space a wrapped line ends with counts, up to that width).
        let lineWidth: CGFloat
        /// From its top to its first line's baseline.
        let firstBaseline: CGFloat
        /// The text to lay out at that width: the text given, with more space after a pixel block whose height
        /// wasn't a whole number of pixels.
        let text: NSAttributedString
    }

    /// A text laid out as it is: its size, its widest line, first baseline, and each paragraph's range and height
    /// (from its first line's top to its last line's bottom).
    private struct Natural {
        let size: CGSize
        let lineWidth: CGFloat
        let firstBaseline: CGFloat
        let paragraphs: [(range: NSRange, height: CGFloat)]
    }

    private final class Key: NSObject {
        let text: NSAttributedString
        let width: CGFloat?
        let scale: CGFloat

        init(_ text: NSAttributedString, _ width: CGFloat?, _ scale: CGFloat) {
            self.text = text
            self.width = width
            self.scale = scale
        }

        override var hash: Int { text.hash ^ (width?.hashValue ?? 0) ^ scale.hashValue }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? Key, width == other.width, scale == other.scale else { return false }
            return text === other.text || text.isEqual(to: other.text)
        }
    }

    private final class Box<Value> {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    private static func cache<Value>() -> NSCache<Key, Box<Value>> {
        let cache = NSCache<Key, Box<Value>>()
        cache.countLimit = 2000
        return cache
    }

    private static let measured: NSCache<Key, Box<Measured>> = cache()
    private static let natural: NSCache<Key, Box<Natural>> = cache()

    private static let contentStorage = NSTextContentStorage()
    private static let layoutManager: NSTextLayoutManager = {
        let manager = NSTextLayoutManager()
        let container = NSTextContainer(size: .zero)
        container.lineFragmentPadding = 0
        manager.textContainer = container
        contentStorage.addTextLayoutManager(manager)
        return manager
    }()

    /// `pixels` whole pixels in points, as SwiftUI turns them into a text's size or guide: times the pixel's size
    /// rather than divided by the scale, which can differ in the last bit. A size made the same way is SwiftUI's own
    /// to that bit, so it stacks exactly as SwiftUI's texts do and SwiftUI takes it without rounding it up again.
    nonisolated static func onPixels(_ pixels: CGFloat, scale: CGFloat) -> CGFloat { pixels * (1 / scale) }

    static func measure(_ text: NSAttributedString, width: CGFloat?, scale: CGFloat) -> Measured {
        let key = Key(text, width, scale)
        if let hit = measured.object(forKey: key) { return hit.value }
        let scale = max(scale, 1)
        // A thousandth of a pixel of slack: a size that is a whole number of pixels can come out a hair over it.
        let up = { (value: CGFloat) in onPixels((value * scale - 0.001).rounded(.up), scale: scale) }
        var laid = natural(text, width: width)
        var shown = text
        // Each pixel block's height rounded up, as space after it: the paragraphs after it move down by what was
        // added, and each starts on a pixel.
        var snapped: NSMutableAttributedString?
        for paragraph in laid.paragraphs.dropLast() {
            let extra = up(paragraph.height) - paragraph.height
            let block = text.attribute(.atelierPixelBlock, at: paragraph.range.location, effectiveRange: nil)
            guard extra > 0, block != nil else { continue }
            let copy = snapped ?? NSMutableAttributedString(attributedString: text)
            snapped = copy
            let range = paragraph.range
            let style = (copy.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?
                .mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            style.paragraphSpacing += extra
            copy.addAttribute(.paragraphStyle, value: style, range: range)
        }
        if let snapped {
            shown = snapped
            laid = natural(snapped, width: width)
        }
        let size = CGSize(width: up(laid.size.width), height: up(laid.size.height))
        let result = Measured(size: size, lineWidth: up(laid.lineWidth), firstBaseline: laid.firstBaseline, text: shown)
        measured.setObject(Box(result), forKey: key)
        return result
    }

    /// From the top to the first line's baseline, at `width`.
    static func firstBaseline(of text: NSAttributedString, width: CGFloat?) -> CGFloat {
        natural(text, width: width).firstBaseline
    }

    private static func natural(_ text: NSAttributedString, width: CGFloat?) -> Natural {
        let key = Key(text, width, 0)
        if let hit = natural.object(forKey: key) { return hit.value }
        let manager = layoutManager
        manager.textContainer?.size = CGSize(width: width ?? CGFloat.greatestFiniteMagnitude, height: 0)
        contentStorage.attributedString = text
        let document = manager.documentRange
        manager.ensureLayout(for: document)
        let used = manager.usageBoundsForTextContainer
        var firstBaseline: CGFloat?
        var lineWidth: CGFloat = 0
        var aligned = false
        var paragraphs: [(range: NSRange, height: CGFloat)] = []
        manager.enumerateTextLayoutFragments(from: document.location, options: []) { fragment in
            let lines = fragment.textLineFragments
            guard let first = lines.first, let last = lines.last else { return true }
            if firstBaseline == nil {
                firstBaseline = fragment.layoutFragmentFrame.minY + first.typographicBounds.minY + first.glyphOrigin.y
            }
            // A line's bounds, as SwiftUI measures a text's lines: the space a wrapped line ends with counts, up to
            // the width offered (it hangs past it), and its line break doesn't.
            for line in lines {
                lineWidth = max(lineWidth, fragment.layoutFragmentFrame.minX + line.typographicBounds.maxX)
            }
            if let style = (fragment.textElement as? NSTextParagraph)?.attributedString
                .attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
               style.alignment == .center || style.alignment == .right {
                aligned = true
            }
            let range = fragment.rangeInElement
            let start = contentStorage.offset(from: document.location, to: range.location)
            let length = contentStorage.offset(from: range.location, to: range.endLocation)
            paragraphs.append((NSRange(location: start, length: length),
                               last.typographicBounds.maxY - first.typographicBounds.minY))
            return true
        }
        // A centred or right-aligned paragraph's lines stand where the alignment put them, in either writing
        // direction, and lose the space they end with where it would pass the width: its widest line is measured
        // flush left, where it breaks the same way (alignment moves a line, never breaks it).
        if aligned { lineWidth = natural(flushLeft(text), width: width).lineWidth }
        let result = Natural(size: used.size, lineWidth: lineWidth, firstBaseline: firstBaseline ?? 0,
                             paragraphs: paragraphs)
        natural.setObject(Box(result), forKey: key)
        return result
    }

    /// Whether a paragraph of `text` is centred or aligned right.
    static func hasAlignedParagraph(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            guard let style = value as? NSParagraphStyle, style.alignment == .center || style.alignment == .right
            else { return }
            found = true
            stop.pointee = true
        }
        return found
    }

    /// `text` with its centred and right-aligned paragraphs set flush left.
    private static func flushLeft(_ text: NSAttributedString) -> NSAttributedString {
        let copy = NSMutableAttributedString(attributedString: text)
        copy.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: copy.length)) { value, range, _ in
            guard let style = value as? NSParagraphStyle, style.alignment == .center || style.alignment == .right,
                  let left = style.mutableCopy() as? NSMutableParagraphStyle else { return }
            left.alignment = .left
            copy.addAttribute(.paragraphStyle, value: left, range: range)
        }
        return copy
    }
}
