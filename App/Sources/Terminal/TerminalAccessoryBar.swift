import AtelierCore
import SwiftTerm
import UIKit

/// The keys an iPhone keyboard lacks: Esc · Tab · Ctrl (sticky: applies to the next key) · arrows (repeat while held)
/// · the return key · Paste. Two places use them: above the keyboard (the terminal's input accessory), and on a phone
/// at the bottom of the screen while the keyboard is closed (`DockedKeys`, in the app's own window: keys docked by the
/// system with no keyboard take no touches). On a phone the keyboard's own key comes last: at the bottom it opens the
/// keyboard, above it it closes it, and dragging the keys down closes it too. The return key is Return at the bottom
/// (a menu's choice) and ⇧⏎ above the keyboard (ESC CR, Claude Code's newline: the keyboard has Return).
/// A plain view, not a `UIInputView`: one of those takes no touches and isn't hittable outside the keyboard.
final class TerminalAccessoryBar: UIView {
    enum Place { case aboveKeyboard, bottom }

    let place: Place
    weak var terminal: AtelierTerminalView? {
        didSet {
            guard terminal !== oldValue else { return }
            observeControl()
            rebuild()
        }
    }
    /// A phone's terminal: the keyboard's key comes last.
    var withKeyboardKey = false {
        didSet { if withKeyboardKey != oldValue { rebuild() } }
    }
    var toggleKeyboard: (() -> Void)?
    var hideKeyboard: (() -> Void)?

    private let stack = UIStackView()
    private var ctrlButton: UIButton?
    private var repeatTimer: Timer?
    private let haptics = UIImpactFeedbackGenerator(style: .light)
    /// The colors the keys wear: the look the app wears.
    private var palette = LiveLook.shared.look.palette
    private var controlObservers: [NSObjectProtocol] = []
    private var dragHid = false
    /// The bar's height: the hairline, then the keys' row.
    static let rowHeight: CGFloat = 50
    /// Ctrl armed or released from either place's keys: the other place's Ctrl follows.
    static let controlChanged = Notification.Name("TerminalAccessoryBar.controlChanged")

    init(terminal: AtelierTerminalView?, place: Place) {
        self.place = place
        self.terminal = terminal
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: Self.rowHeight))
        autoresizingMask = .flexibleWidth
        backgroundColor = UIColor(palette.bg1)
        isAccessibilityElement = false
        accessibilityContainerType = .semanticGroup
        accessibilityLabel = "Terminal keys"
        accessibilityIdentifier = place == .bottom ? "terminal-keys-bottom" : "terminal-keys"
        build()
        observeControl()
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from storyboards") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.rowHeight) }

    /// Wears another look: the keys are made again in its colors.
    func wear(_ palette: ThemePalette) {
        guard palette != self.palette else { return }
        self.palette = palette
        backgroundColor = UIColor(palette.bg1)
        rebuild()
    }

    private func observeControl() {
        controlObservers.forEach(NotificationCenter.default.removeObserver)
        controlObservers = []
        guard let terminal else { return }
        for name in [Notification.Name.terminalViewControlModifierReset, Self.controlChanged] {
            controlObservers.append(NotificationCenter.default.addObserver(forName: name, object: terminal,
                                                                          queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.styleCtrl() }
            })
        }
    }

    private func rebuild() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        subviews.forEach { $0.removeFromSuperview() }
        build()
    }

    private func build() {
        let hairline = UIView()
        hairline.backgroundColor = UIColor(palette.line)
        hairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairline)

        // The keys sharing the width, so all of them (Paste and the keyboard's included) fit a phone; capped on iPad.
        stack.axis = .horizontal
        // Tight gaps: ten keys on a phone, and Paste (the system's) draws nothing when it gets too narrow.
        stack.spacing = 4
        stack.alignment = .center
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let fill = stack.widthAnchor.constraint(equalTo: widthAnchor, constant: -12)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            fill,
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 620),
        ])

        let esc = key(title: "esc", label: "Escape", id: "key-esc") { $0.send([0x1b]) }
        let tab = key(title: "tab", label: "Tab", id: "key-tab") { $0.send([0x09]) }
        let ctrl = key(title: "ctrl", label: "Control", id: "key-ctrl") { terminal in
            terminal.controlModifier.toggle()
            NotificationCenter.default.post(name: Self.controlChanged, object: terminal)
        }
        ctrlButton = ctrl
        let arrows = [
            arrow("arrow.left", label: "Left", id: "key-left") { $0.sendKeyLeft() },
            arrow("arrow.up", label: "Up", id: "key-up") { $0.sendKeyUp() },
            arrow("arrow.down", label: "Down", id: "key-down") { $0.sendKeyDown() },
            arrow("arrow.right", label: "Right", id: "key-right") { $0.sendKeyRight() },
        ]
        let enter: UIButton
        if place == .bottom {
            enter = symbolKey("return", label: "Return", id: "key-newline") { $0.send([0x0d]) }
        } else {
            // ESC CR: a newline inside Claude Code's prompt, where the keyboard's Return would send it.
            enter = key(title: "⇧⏎", label: "New line", id: "key-newline") { $0.send([0x1b, 0x0d]) }
        }
        var keys = [esc, tab, ctrl] + arrows + [enter, pasteControl()]
        if withKeyboardKey { keys.append(keyboardKey()) }
        for view in keys { stack.addArrangedSubview(view) }
        // A wider gap between the groups.
        stack.setCustomSpacing(9, after: ctrl)
        stack.setCustomSpacing(9, after: arrows[3])
        styleCtrl()
    }

    private func baseConfiguration() -> UIButton.Configuration {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = UIColor(palette.bg3)
        configuration.baseForegroundColor = UIColor(palette.text2)
        configuration.background.strokeColor = UIColor(palette.lineStrong)
        configuration.background.strokeWidth = 1
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = 8
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
        return configuration
    }

    private func pressAction(_ action: @escaping (AtelierTerminalView) -> Void) -> UIAction {
        UIAction { [weak self] _ in
            guard let self, let terminal = self.terminal else { return }
            self.haptics.impactOccurred(intensity: 0.6)
            action(terminal)
        }
    }

    private func key(title: String, label: String, id: String,
                     action: @escaping (AtelierTerminalView) -> Void) -> UIButton {
        var configuration = baseConfiguration()
        var attributes = AttributeContainer()
        attributes.font = UIFont(name: "JetBrainsMonoNL-Medium", size: 13) ?? .monospacedSystemFont(ofSize: 13, weight: .medium)
        configuration.attributedTitle = AttributedString(title, attributes: attributes)
        // One line always: a narrow key clips its label's padding, never wraps "ctrl".
        configuration.titleLineBreakMode = .byClipping
        let button = UIButton(configuration: configuration, primaryAction: pressAction(action))
        finish(button, label: label, id: id, minWidth: 30)
        return button
    }

    private func symbolKey(_ symbol: String, label: String, id: String,
                           action: @escaping (AtelierTerminalView) -> Void) -> UIButton {
        var configuration = baseConfiguration()
        configuration.image = UIImage(systemName: symbol,
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        let button = UIButton(configuration: configuration, primaryAction: pressAction(action))
        finish(button, label: label, id: id, minWidth: 30)
        return button
    }

    /// The keyboard's own key, in the brand's violet: at the bottom it opens the keyboard, above it it closes it.
    private func keyboardKey() -> UIButton {
        var configuration = baseConfiguration()
        configuration.baseBackgroundColor = UIColor(palette.violet).withAlphaComponent(0.22)
        configuration.baseForegroundColor = UIColor(palette.violetLight)
        configuration.background.strokeColor = UIColor(palette.violet)
        let opens = place == .bottom
        configuration.image = UIImage(systemName: opens ? "keyboard" : "keyboard.chevron.compact.down",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            self?.haptics.impactOccurred(intensity: 0.6)
            self?.toggleKeyboard?()
        })
        finish(button, label: opens ? "Show keyboard" : "Hide keyboard", id: "toggle-keyboard", minWidth: 30)
        return button
    }

    /// Arrows repeat while held, like a hardware keyboard.
    private func arrow(_ symbol: String, label: String, id: String,
                       action: @escaping @MainActor (AtelierTerminalView) -> Void) -> UIButton {
        var configuration = baseConfiguration()
        configuration.image = UIImage(systemName: symbol,
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        let button = UIButton(configuration: configuration)
        button.addAction(UIAction { [weak self] _ in
            guard let self, let terminal = self.terminal else { return }
            self.haptics.impactOccurred(intensity: 0.5)
            action(terminal)
            self.startRepeat { action(terminal) }
        }, for: .touchDown)
        for event: UIControl.Event in [.touchUpInside, .touchUpOutside, .touchCancel] {
            button.addAction(UIAction { [weak self] _ in self?.stopRepeat() }, for: event)
        }
        finish(button, label: label, id: id, minWidth: 30)
        return button
    }

    private func finish(_ button: UIButton, label: String, id: String, minWidth: CGFloat) {
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: 36),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: minWidth),
        ])
        button.configurationUpdateHandler = { button in
            // Pressed, a key darkens a step; nothing shrinks or shifts.
            button.alpha = button.isHighlighted ? 0.72 : 1
        }
    }

    private func pasteControl() -> UIView {
        let configuration = UIPasteControl.Configuration()
        configuration.displayMode = .iconOnly
        configuration.cornerStyle = .fixed
        configuration.cornerRadius = 8
        configuration.baseBackgroundColor = UIColor(palette.bg3)
        configuration.baseForegroundColor = UIColor(palette.text2)
        let control = UIPasteControl(configuration: configuration)
        control.target = terminal
        control.accessibilityIdentifier = "key-paste"
        control.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            control.heightAnchor.constraint(equalToConstant: 36),
        ])
        return control
    }

    private func styleCtrl() {
        guard let button = ctrlButton, var configuration = button.configuration else { return }
        let armed = terminal?.controlModifier ?? false
        configuration.baseBackgroundColor = UIColor(armed ? palette.violet : palette.bg3)
        configuration.baseForegroundColor = UIColor(armed ? palette.onBrand : palette.text2)
        configuration.background.strokeColor = UIColor(armed ? palette.violetSoft : palette.lineStrong)
        button.configuration = configuration
        button.accessibilityValue = armed ? "on" : "off"
    }

    // MARK: Dragging the keys down

    /// Only above the keyboard on a phone, and only a mostly downward drag.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: self)
        return place == .aboveKeyboard && withKeyboardKey && velocity.y > 0 && velocity.y > abs(velocity.x)
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            dragHid = false
        case .changed, .ended:
            // A short pull is enough: the keyboard takes the rest of the way down.
            if !dragHid, pan.translation(in: self).y > 24 {
                dragHid = true
                stopRepeat()
                hideKeyboard?()
            }
        default:
            break
        }
    }

    private func startRepeat(_ action: @escaping @MainActor () -> Void) {
        stopRepeat()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.065, repeats: true) { _ in
                    MainActor.assumeIsolated { action() }
                }
            }
        }
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }
}
