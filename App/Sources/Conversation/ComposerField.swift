import AtelierCore
import SwiftUI
import UIKit

/// The composer's text field: a text view that grows with its text from one line to six (one while it answers an
/// option of the card, scrolling past them), with its placeholder, in the look the app wears, and taking images from
/// the system's Paste (the edit menu, the keyboard's, ⌘V) as well as text. SwiftUI's own field offers Paste only for
/// text. Its focus follows `focused` both ways.
struct ComposerField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let placeholder: String
    /// What VoiceOver calls it.
    let label: String
    /// An option of the card takes the text: one line, and no images.
    let answering: Bool
    let enabled: Bool
    /// A paste's images (it held no text), handed over to the composer.
    let pasteImages: ([NSItemProvider]) -> Void
    /// The palette worn: read by the composer, so a new look redraws the field.
    let palette: ThemePalette

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ComposerTextView {
        let view = ComposerTextView()
        view.delegate = context.coordinator
        view.text = text
        return view
    }

    func updateUIView(_ view: ComposerTextView, context: Context) {
        context.coordinator.parent = self
        // Text set from outside (sent, given back); never while the keyboard composes a word.
        if view.text != text, view.markedTextRange == nil { view.text = text }
        view.placeholder = placeholder
        view.accessibilityLabel = label
        view.maxLines = answering ? 1 : 6
        view.acceptsImages = !answering
        view.onPasteImages = pasteImages
        view.wear(palette)
        if view.isEditable != enabled {
            view.isEditable = enabled
            view.isSelectable = enabled
        }
        if focused, enabled {
            view.focusWhenPossible()
        } else {
            view.wantsFocus = false
            if view.isFirstResponder { context.coordinator.resignSoon(view) }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: ComposerTextView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? view.bounds.width
        // Squeezed (the keyboard up at the largest text sizes), it takes the room it is given and fits in it.
        let room = proposal.height.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        return CGSize(width: width, height: view.height(forWidth: max(width, 1), room: room))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerField

        /// A resign waits for the next turn.
        private var resigning = false

        init(_ parent: ComposerField) {
            self.parent = parent
        }

        /// Lets the keyboard go on the next turn, never inside SwiftUI's update: a resign asks the hosting view for the
        /// next responder, which updates SwiftUI's graph again from inside its own update. With background work shown
        /// above the composer that update met itself and looped for good (the app froze on Send). Not if the field is
        /// wanted focused again by then.
        func resignSoon(_ view: UITextView) {
            guard !resigning else { return }
            resigning = true
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self else { return }
                self.resigning = false
                guard let view, view.isFirstResponder, !(self.parent.focused && self.parent.enabled) else { return }
                view.resignFirstResponder()
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            (textView as? ComposerTextView)?.textChanged()
            if parent.text != textView.text { parent.text = textView.text }
        }

        // Focus changes can come from inside `updateUIView` (a resign it asked for): SwiftUI's state is written on the
        // next turn, from what the view has then.
        func textViewDidBeginEditing(_ textView: UITextView) {
            followFocus(of: textView)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            (textView as? ComposerTextView)?.wantsFocus = false
            followFocus(of: textView)
        }

        private func followFocus(of textView: UITextView) {
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView else { return }
                if self.parent.focused != textView.isFirstResponder { self.parent.focused = textView.isFirstResponder }
            }
        }
    }
}

/// The text view behind `ComposerField`.
final class ComposerTextView: UITextView {
    var placeholder = "" {
        didSet {
            guard placeholder != oldValue else { return }
            placeholderLabel.text = placeholder
            invalidateIntrinsicContentSize()
        }
    }
    /// Text set from code (a draft brought back, a send's text given back) hides or shows the placeholder as typing
    /// does.
    override var text: String! {
        didSet { textChanged() }
    }
    /// The most lines shown before it scrolls.
    var maxLines = 6 {
        didSet { if maxLines != oldValue { invalidateIntrinsicContentSize() } }
    }
    /// A paste of images is taken (not while answering an option of the card).
    var acceptsImages = true
    var onPasteImages: (([NSItemProvider]) -> Void)?
    /// Focus was asked for before the view could take it (not in a window yet).
    var wantsFocus = false
    /// Debug's `-ExposeMotion YES`: the placeholder shows up to accessibility as `composer-placeholder` while it is
    /// drawn, so a UI test sees whether it is (it is no element of its own otherwise: the field reads it out).
    nonisolated(unsafe) static var exposesPlaceholder = false
    private let placeholderLabel = UILabel()
    private var palette: ThemePalette?

    /// Instrument Sans at 15.5 pt, growing with Dynamic Type as the body's text does.
    static var textFont: UIFont {
        let base = UIFont(name: "InstrumentSans-Regular", size: 15.5) ?? .systemFont(ofSize: 15.5)
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: base)
    }

    init() {
        super.init(frame: .zero, textContainer: nil)
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        font = Self.textFont
        adjustsFontForContentSizeCategory = true
        isScrollEnabled = false
        showsHorizontalScrollIndicator = false
        // Nothing it draws (the placeholder squeezed) goes past the field.
        clipsToBounds = true
        accessibilityIdentifier = "composer-field"
        placeholderLabel.font = Self.textFont
        placeholderLabel.adjustsFontForContentSizeCategory = true
        // A long placeholder (an option of the card's) wraps, at large text sizes too (`layoutSubviews`).
        placeholderLabel.lineBreakMode = .byTruncatingTail
        placeholderLabel.isAccessibilityElement = Self.exposesPlaceholder
        placeholderLabel.accessibilityIdentifier = Self.exposesPlaceholder ? "composer-placeholder" : nil
        addSubview(placeholderLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from storyboards") }

    /// The placeholder while there is no text, as a text field's: what VoiceOver and UI tests read for it.
    @objc var accessibilityPlaceholderValue: String? { text.isEmpty ? placeholder : nil }

    /// The placeholder wraps in the room the field has: all of it as the field grows for it, its lines cut short
    /// with "…" when the field gets less (the keyboard up at the largest text sizes squeezes the composer).
    override func layoutSubviews() {
        super.layoutSubviews()
        let line = placeholderLabel.font.lineHeight
        placeholderLabel.numberOfLines = max(1, Int((bounds.height + 1) / max(line, 1)))
        let height = min(placeholderHeight(forWidth: bounds.width), max(bounds.height, line))
        placeholderLabel.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
    }

    /// The whole placeholder's height at `width`, every line of it.
    private func placeholderHeight(forWidth width: CGFloat) -> CGFloat {
        let font = placeholderLabel.font ?? Self.textFont
        let box = (placeholder as NSString).boundingRect(
            with: CGSize(width: max(width, 1), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil)
        return ceil(box.height)
    }

    /// The text changed: the placeholder shows only while there is none, and the height follows.
    func textChanged() {
        placeholderLabel.isHidden = !text.isEmpty
        // UI tests see a hidden label that still has an identifier: the probe is named only while it is drawn.
        let probe = Self.exposesPlaceholder && !placeholderLabel.isHidden
        placeholderLabel.isAccessibilityElement = probe
        placeholderLabel.accessibilityIdentifier = probe ? "composer-placeholder" : nil
        invalidateIntrinsicContentSize()
    }

    /// Wears the palette: the text, the caret, the placeholder and the keyboard's appearance.
    func wear(_ palette: ThemePalette) {
        guard palette != self.palette else { return }
        self.palette = palette
        textColor = UIColor(palette.text)
        tintColor = UIColor(palette.violetLight)
        placeholderLabel.textColor = UIColor(palette.text3)
        let appearance: UIKeyboardAppearance = palette.appearance == .light ? .light : .dark
        if keyboardAppearance != appearance {
            keyboardAppearance = appearance
            if isFirstResponder { reloadInputViews() }
        }
    }

    /// The height for the text at `width`: one line at least, `maxLines` at most, scrolling past them; while empty,
    /// the whole placeholder. Never more than `room` (but one line) when the layout has no more to give.
    func height(forWidth width: CGFloat, room: CGFloat? = nil) -> CGFloat {
        let line = ceil((font ?? Self.textFont).lineHeight)
        let most = max(line, room ?? .greatestFiniteMagnitude)
        if text.isEmpty {
            if isScrollEnabled { isScrollEnabled = false }
            return min(max(line, placeholderHeight(forWidth: width)), most)
        }
        let fitting = sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let cap = min(ceil((font ?? Self.textFont).lineHeight * CGFloat(maxLines)), most)
        let scrolls = fitting > cap + 1
        if isScrollEnabled != scrolls { isScrollEnabled = scrolls }
        return min(max(fitting, line), cap)
    }

    /// Takes the focus now, or as soon as it is in a window.
    func focusWhenPossible() {
        guard !isFirstResponder else { return }
        wantsFocus = true
        DispatchQueue.main.async { [weak self] in self?.takeFocusIfWanted() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        takeFocusIfWanted()
    }

    private func takeFocusIfWanted() {
        guard wantsFocus, window != nil, isEditable, !isFirstResponder else { return }
        if becomeFirstResponder() { wantsFocus = false }
    }

    // MARK: Paste

    /// Paste shows for images too, but only where they are taken: never for an option of the card, which answers
    /// with words. With the Debug clipboard standing in, the system pasteboard is never asked.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)) {
            if ImageClipboard.pastesImages { return isEditable && acceptsImages }
            if ImageClipboard.standsIn { return false }
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        if ImageClipboard.pastesImages {
            if acceptsImages { onPasteImages?(ImageClipboard.itemProviders()) }
            return
        }
        guard !ImageClipboard.standsIn else { return }
        super.paste(sender)
    }
}
