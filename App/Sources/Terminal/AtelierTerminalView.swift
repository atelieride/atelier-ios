import AtelierCore
import SwiftTerm
import UIKit
import UniformTypeIdentifiers

/// SwiftTerm's terminal in the look the app wears (`apply`: its theme's terminal colors, font, size, line height and
/// cursor), pasting text or images through `UIPasteControl` and the edit menu (no paste prompt; an image goes to the
/// computer, which types its file's path, as Atelier's own Paste does), scrolling a program that tracks the mouse as a
/// list scrolls (`ProgramScroll`), and reading its visible text to VoiceOver.
final class AtelierTerminalView: TerminalView {
    /// Set before SwiftTerm's own setup, which adds its recognizers through `addGestureRecognizer`.
    private let programScroll = ProgramScroll()
    /// The look applied last; nil before the first.
    private(set) var applied: EffectiveLook?
    /// Debug's `-SteadyCaret YES`: XCTest waits for the app to go idle, which a blinking caret never lets it do.
    nonisolated(unsafe) static var steadyCaret = false
    /// A paste's images (it held no text), for the screen to send.
    var onPasteImages: (([NSItemProvider]) -> Void)?

    init() {
        let look = TerminalLook.phone
        super.init(frame: .zero, font: Self.font(.regular, look),
                   options: TerminalOptions(cols: 80, rows: 25, cursorStyle: Self.cursorStyle(look)))
        // The Paste key (`UIPasteControl`) follows this: text, and images too.
        pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [
            UTType.utf8PlainText.identifier, UTType.plainText.identifier, UTType.text.identifier,
            UTType.image.identifier,
        ])
        accessibilityIdentifier = "terminal"
        accessibilityLabel = "Terminal"
        programScroll.attach(to: self)
        apply(LiveLook.shared.look)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from storyboards") }

    private enum Face { case regular, bold, italic, boldItalic }

    /// A face of the look's font at its size: the family when this phone has it (`TerminalFonts.family`), else
    /// JetBrains Mono; SF Mono is the system's monospaced font.
    private static func font(_ face: Face, _ look: TerminalLook) -> UIFont {
        let size = CGFloat(look.size)
        let bold = face == .bold || face == .boldItalic
        let italic = face == .italic || face == .boldItalic
        let family = TerminalFonts.family(look.font) { !UIFont.fontNames(forFamilyName: $0).isEmpty }
        switch family {
        case TerminalFonts.system:
            let base = UIFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
            guard italic, let slanted = base.fontDescriptor.withSymbolicTraits(.traitItalic) else { return base }
            return UIFont(descriptor: slanted, size: size)
        case TerminalFonts.bundled:
            let name = switch face {
            case .regular: "JetBrainsMonoNL-Regular"
            case .bold: "JetBrainsMonoNL-Bold"
            case .italic: "JetBrainsMonoNL-Italic"
            case .boldItalic: "JetBrainsMonoNL-BoldItalic"
            }
            // Falls back to SF Mono if the bundled font is missing.
            return UIFont(name: name, size: size) ?? .monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        default:
            var traits: UIFontDescriptor.SymbolicTraits = []
            if bold { traits.insert(.traitBold) }
            if italic { traits.insert(.traitItalic) }
            let descriptor = UIFontDescriptor(fontAttributes: [.family: family])
            return UIFont(descriptor: descriptor.withSymbolicTraits(traits) ?? descriptor, size: size)
        }
    }

    private static func cursorStyle(_ look: TerminalLook) -> CursorStyle {
        let blink = look.blink && !steadyCaret
        return switch look.cursor {
        case .bar: blink ? .blinkBar : .steadyBar
        case .block: blink ? .blinkBlock : .steadyBlock
        case .underline: blink ? .blinkUnderline : .steadyUnderline
        }
    }

    /// Dresses the terminal in `look`; only what changed is redone, and the size only when the font or the line
    /// height did (a new cell size: the container lays the terminal out again).
    func apply(_ look: EffectiveLook) {
        guard look != applied else { return }
        let old = applied
        applied = look
        if old?.terminal.font != look.terminal.font || old?.terminal.size != look.terminal.size {
            setFonts(normal: Self.font(.regular, look.terminal), bold: Self.font(.bold, look.terminal),
                     italic: Self.font(.italic, look.terminal), boldItalic: Self.font(.boldItalic, look.terminal))
        }
        if old?.terminal.lineHeight != look.terminal.lineHeight { lineSpacing = CGFloat(look.terminal.lineHeight) }
        if old?.terminal.cursor != look.terminal.cursor || old?.terminal.blink != look.terminal.blink {
            setCursorStyle(Self.cursorStyle(look.terminal))
        }
        if old?.terminalPalette != look.terminalPalette { applyColors(look.terminalPalette) }
        keyboardAppearance = look.palette.appearance == .light ? .light : .dark
    }

    private func applyColors(_ palette: TerminalPalette) {
        let background = UIColor(palette.background)
        nativeBackgroundColor = background
        nativeForegroundColor = UIColor(palette.foreground)
        layer.backgroundColor = background.cgColor
        // SwiftTerm clears each frame to transparent and lets the layer color show through; an opaque view gets an
        // alpha-less backing store where that clear paints black.
        isOpaque = false
        caretColor = UIColor(palette.cursor)
        selectedTextBackgroundColor = UIColor(palette.selection)
        installColors(palette.ansi.map { SwiftTerm.Color(red8: UInt16($0.red), green8: UInt16($0.green), blue8: UInt16($0.blue)) })
        // A light terminal holds programs' colors to a readable contrast, as Atelier's terminals do.
        minimumContrastRatio = palette.appearance == .light ? 4.5 : 1
        indicatorStyle = palette.appearance == .light ? .black : .white
    }

    // MARK: Scrolling

    /// SwiftTerm adds its one-finger wheel when a program starts tracking the mouse: it waits for ours.
    override func addGestureRecognizer(_ recognizer: UIGestureRecognizer) {
        super.addGestureRecognizer(recognizer)
        programScroll.adopt(recognizer)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit != nil, event?.type == .touches { programScroll.touchedDown() }
        return hit
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { programScroll.stopGlide() }
    }

    /// A drag that scrolls nothing because the phone only looks at a program's own screen starts (true) or ends.
    var onLookingDrag: ((Bool) -> Void)? {
        get { programScroll.onLookingDrag }
        set { programScroll.onLookingDrag = newValue }
    }

    /// VoiceOver's scroll up or down over that same screen is answered as such a drag is.
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard direction == .up || direction == .down, programScroll.onlyLooksAtProgramScreen, let onLookingDrag else {
            return super.accessibilityScroll(direction)
        }
        onLookingDrag(true)
        onLookingDrag(false)
        return true
    }

    // MARK: Paste

    /// The Paste key's: text first, as before; images when there is no text.
    override func paste(itemProviders: [NSItemProvider]) {
        guard let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: String.self) }) else {
            let images = ImageIntake.images(in: itemProviders)
            if !images.isEmpty { onPasteImages?(images) }
            return
        }
        _ = provider.loadObject(ofClass: String.self) { [weak self] string, _ in
            guard let string else { return }
            Task { @MainActor in self?.pasteText(string) }
        }
    }

    /// The edit menu's and the keyboard's: SwiftTerm reads only text, so a clipboard of images alone would paste
    /// nothing. With the Debug clipboard standing in, the system pasteboard is never read.
    override func paste(_ sender: Any?) {
        if ImageClipboard.pastesImages {
            // The images alone: a link copied with a picture isn't one.
            let images = ImageIntake.images(in: ImageClipboard.itemProviders())
            if !images.isEmpty { onPasteImages?(images) }
            return
        }
        guard !ImageClipboard.standsIn else { return }
        super.paste(sender)
    }

    // MARK: Accessibility

    /// The screen's last lines as text: what VoiceOver reads, and what UI tests check.
    override var accessibilityValue: String? {
        get {
            let text = String(decoding: getBufferAsData(kind: .active), as: UTF8.self)
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
            return lines.suffix(60).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set {}
    }
}
