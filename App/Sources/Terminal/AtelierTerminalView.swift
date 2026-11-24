import SwiftTerm
import UIKit
import UniformTypeIdentifiers

/// SwiftTerm's terminal in Aurora colors and JetBrains Mono, pasting through `UIPasteControl` (no paste prompt),
/// scrolling a program that tracks the mouse as a list scrolls (`ProgramScroll`), and reading its visible text to
/// VoiceOver.
final class AtelierTerminalView: TerminalView {
    static let fontSize: CGFloat = 13
    /// Set before SwiftTerm's own setup, which adds its recognizers through `addGestureRecognizer`.
    private let programScroll = ProgramScroll()

    init() {
        // A steady caret: calmer on a phone, no endless animation (programs may still ask for a blinking one).
        super.init(frame: .zero, font: Self.font(.regular),
                   options: TerminalOptions(cols: 80, rows: 25, cursorStyle: .steadyBlock))
        let bold = Self.font(.bold)
        setFonts(normal: Self.font(.regular), bold: bold, italic: Self.font(.italic), boldItalic: Self.font(.boldItalic))
        applyAurora()
        keyboardAppearance = .dark
        pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [
            UTType.utf8PlainText.identifier, UTType.plainText.identifier, UTType.text.identifier,
        ])
        accessibilityIdentifier = "terminal"
        accessibilityLabel = "Terminal"
        programScroll.attach(to: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from storyboards") }

    private enum Face { case regular, bold, italic, boldItalic }

    private static func font(_ face: Face) -> UIFont {
        let name = switch face {
        case .regular: "JetBrainsMonoNL-Regular"
        case .bold: "JetBrainsMonoNL-Bold"
        case .italic: "JetBrainsMonoNL-Italic"
        case .boldItalic: "JetBrainsMonoNL-BoldItalic"
        }
        // Falls back to SF Mono if the bundled font is missing.
        return UIFont(name: name, size: fontSize)
            ?? .monospacedSystemFont(ofSize: fontSize, weight: face == .bold || face == .boldItalic ? .bold : .regular)
    }

    private func applyAurora() {
        let background = UIColor(hex: 0x08080F)
        nativeBackgroundColor = background
        nativeForegroundColor = UIColor(hex: 0xEEEDFF)
        layer.backgroundColor = background.cgColor
        // SwiftTerm clears each frame to transparent and lets the layer color show through; an opaque view gets an
        // alpha-less backing store where that clear paints black.
        isOpaque = false
        caretColor = UIColor(hex: 0xA78BFA)
        selectedTextBackgroundColor = UIColor(hex: 0x8B5CF6, alpha: 0.35)
        installColors(Self.palette)
        indicatorStyle = .white
    }

    /// The 16 ANSI colors from Aurora's tokens: states for red/green/yellow/blue, the brand pink for magenta, the
    /// workspace teal for cyan, and the text ramp for black/white.
    static let palette: [SwiftTerm.Color] = [
        0x1B1B2E, 0xFB7185, 0x34D399, 0xFBBF24, 0x60A5FA, 0xEC4899, 0x5EEAD4, 0xC9C7E6,
        0x646285, 0xFDA4AF, 0x6EE7B7, 0xFDE68A, 0x93C5FD, 0xF9A8D4, 0x7DD3FC, 0xEEEDFF,
    ].map { hex in
        SwiftTerm.Color(red8: UInt16((hex >> 16) & 0xFF), green8: UInt16((hex >> 8) & 0xFF), blue8: UInt16(hex & 0xFF))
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

    // MARK: Paste

    override func paste(itemProviders: [NSItemProvider]) {
        guard let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: String.self) }) else { return }
        _ = provider.loadObject(ofClass: String.self) { [weak self] string, _ in
            guard let string else { return }
            Task { @MainActor in self?.pasteText(string) }
        }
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
